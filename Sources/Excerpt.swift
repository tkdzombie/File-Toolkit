import PDFKit

/// One comment or one group of marked lines. All coordinates use the same
/// visible, rotated, top-left system as the page editor.
struct Excerpt:Identifiable {
    struct Key:Hashable {
        let page:UUID
        var local:UUID?
        var position:Int?
    }
    var id:Key
    let title:String
    let regions:[CGRect]
    var quote=""
    var comment=""
    var author=""
    var date:Date?
    var marked=false
    var target:AnnotationTarget?
    var area:CGRect { regions.reduce(CGRect.null) { $0.union($1) } }
    private static let labels:[String:String] = [
        "Text":"便笺","FreeText":"文本框","Stamp":"图章","Ink":"手写","Line":"直线",
        "Square":"方框","Circle":"圆形","Polygon":"多边形","PolyLine":"折线","Caret":"插入符"
    ]

    static func read(_ sheet:Sheet,documents:PDFEngine.Documents = .init(),includeQuotes:Bool=true) throws -> [Excerpt] {
        try Task.checkCancellation()
        guard !sheet.covered else { return [] }
        let stamp=try InputSnapshot([sheet])
        let limit=sheet.crop.insetBy(dx:-0.000001,dy:-0.000001)
        var items=[Excerpt]()
        var barriers=sheet.notes.filter { !$0.kind.isMarkup }.map(\.box)
        if sheet.isPDF {
            let doc=try documents.document(for:sheet)
            guard doc.allowsCopying,sheet.index>=0,sheet.index<doc.pageCount,
                  let page=doc.page(at:sheet.index) else { throw DeskError("无法读取本页批注。") }
            let rotation=page.rotation
            defer { if rotation != page.rotation { page.rotation=rotation } }
            if sheet.turns != 0 { page.rotation=(rotation+sheet.turns*90)%360 }
            let matrix=page.transform(for:.cropBox)
            let frame=page.bounds(for:.cropBox).applying(matrix)
            guard !frame.isEmpty, frame.width.isFinite,frame.height.isFinite else { throw DeskError("页面尺寸无效。") }
            func map(_ rect:CGRect) -> CGRect {
                let box=rect.applying(matrix)
                return CGRect(x:(box.minX-frame.minX)/frame.width,y:(frame.maxY-box.maxY)/frame.height,
                              width:box.width/frame.width,height:box.height/frame.height)
            }
            for (i,note) in page.annotations.enumerated() {
                try Task.checkCancellation()
                guard note.shouldDisplay,let type=note.type else { continue }
                let kind=NoteKind.markups.first { $0.subtype==type }
                let outer=map(note.bounds)
                if type=="Widget" || type=="Redact" { barriers.append(outer) }
                guard let title=kind?.rawValue ?? labels[type] else { continue }
                let message=(note.contents ?? "").trimmingCharacters(in:.whitespacesAndNewlines)
                guard kind != nil || !message.isEmpty else { continue }
                var lines=[CGRect]()
                if kind != nil, let points=note.quadrilateralPoints, !points.isEmpty {
                    guard points.count.isMultiple(of:4),points.count<=131_072 else { continue }
                    for pos in stride(from:0,to:points.count,by:4) {
                        let quad=points[pos..<(pos+4)].map(\.pointValue)
                        let xs=quad.map(\.x),ys=quad.map(\.y)
                        let left=xs.min()!,bottom=ys.min()!
                        let rect=CGRect(x:note.bounds.minX+left,y:note.bounds.minY+bottom,
                                        width:xs.max()!-left,height:ys.max()!-bottom)
                        if rect.isEmpty || !note.bounds.insetBy(dx:-0.5,dy:-0.5).contains(rect) { lines=[]; break }
                        lines.append(map(rect))
                    }
                } else { lines=[outer] }
                guard !lines.isEmpty, lines.allSatisfy({ !$0.isEmpty && limit.contains($0) }) else { continue }
                let key=Key(page:sheet.id,position:i)
                let target=AnnotationTarget(note,kind:type,on:sheet)
                items.append(Excerpt(id:key,title:title,regions:lines,comment:message,
                                     author:note.userName ?? "",date:note.modificationDate,marked:kind != nil,target:target))
            }
        }
        for note in sheet.notes where note.kind.isMarkup && note.regions.allSatisfy(limit.contains) {
            items.append(Excerpt(id:Key(page:sheet.id,local:note.id),title:note.kind.rawValue,regions:note.regions,
                                 comment:note.comment,marked:true))
        }
        if includeQuotes,items.contains(where:\.marked),let map=try PageText(sheet.basePage),
           let ink=try? VisibleInk(sheet) {
            for i in items.indices where items[i].marked {
                try Task.checkCancellation()
                let regions=items[i].regions
                guard !regions.contains(where: { rect in barriers.contains(where:{ $0.intersects(rect) }) }) else { continue }
                items[i].quote=try map.excerpt(regions,ink:ink)
            }
        }
        try Task.checkCancellation()
        try stamp.validate()
        return items.sorted { a,b in
            let first=a.area,second=b.area
            return first.minY==second.minY ? first.minX<second.minX : first.minY<second.minY
        }
    }
}

extension Desk {
    func saveReviewedPDF() {
        guard tool == .highlights, !home, busy==nil, !pages.isEmpty,activeDraft==nil else { return }
        var settings=ExportOptions()
        settings.clipToPixels=options.clipToPixels
        let job=ExportJob(pages:pages,tool:.annotate,options:settings,originals:originals)
        do { save(job,to:try job.automaticDestination(in:directory),replace:false) }
        catch { self.error=error.localizedDescription }
    }

    func copyExcerpt(_ entry:Excerpt,to board:NSPasteboard = .general) {
        guard tool == .highlights,busy==nil,let page=current,page.id==entry.id.page,!page.covered,
              entry.regions.allSatisfy(page.crop.insetBy(dx:-1e-6,dy:-1e-6).contains),
              entry.id.local==nil || page.notes.contains(where:{ $0.id==entry.id.local && $0.comment==entry.comment }) else { return }
        let text=[entry.quote,entry.comment].filter { !$0.isEmpty }.joined(separator:"\n")
        guard !text.isEmpty else { return }
        do {
            _=try InputSnapshot([page])
            board.clearContents()
            guard board.setString(text,forType:.string) else { throw DeskError("无法拷贝摘录。") }
            toast("已拷贝摘录")
        } catch { self.error=error.localizedDescription }
    }
}
