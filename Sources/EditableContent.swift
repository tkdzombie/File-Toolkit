import AppKit
import PDFKit

/// Owns an isolated single-page copy. The editor works on real text-show
/// operations and placed images, never on a screenshot of the page.
final class EditableContent {
    enum Ink:String, CaseIterable { case original = "原色", black = "黑", blue = "蓝", red = "红" }
    enum Change {
        case remove
        case transform(dx:CGFloat,dy:CGFloat,scale:CGFloat,turns:Int)
        case text(String,Ink)
        case paragraph(ParagraphRegion,ParagraphEdit)
        case image(Data)
        case illustration(PictureEdit)
    }

    struct Item: Identifiable, Equatable {
        let id:Int
        let indices:[Int]
        let sourceBox:CGRect
        let text:String?
        let box:CGRect    // top-left in the visible, rotated and trimmed page
        let movable:Bool
        let font:String
        let rgba:[Int]
        let angle:CGFloat
        let pointSize:CGFloat
        let baseline:CGPoint
        var image:ImagePlacement?
        var container:Int?
        var limit:CGRect = Sheet.full
        var horizontal:Bool { abs(sin(angle*2)) < 0.001 }
        func moved(dx:CGFloat,dy:CGFloat) -> CGRect {
            box.offsetBy(dx:min(limit.maxX-box.maxX,max(limit.minX-box.minX,dx)),
                         dy:min(limit.maxY-box.maxY,max(limit.minY-box.minY,dy)))
        }
    }

    private struct Raw: Decodable {
        let id:Int
        let movable:Bool
        let l,b,r,t,a,s:CGFloat
        let em,x,y:CGFloat?
        let image:String?
        let path:[String]?
        let container:Int?
        let clip:[CGFloat]?
        let c,d:CGFloat?
        let font:String?
        let rgb:[Int]?
        let text:String?
    }

    private let scratch:Scratch
    private let snapshot:InputSnapshot
    private let isolated:URL
    private let media:CGRect
    private let toView:CGAffineTransform
    private let crop:CGRect
    private let full:CGSize
    private let pageID:UUID
    let size:CGSize
    let items:[Item]
    private let pieces:[Item]
    private static let bounds = CGRect(x:0,y:0,width:1,height:1)
    private static let unsupported = DeskError("此页的图文结构较复杂。可用“填写签名”添加内容，或转为 Word。")

    init(_ sheet:Sheet) throws {
        guard !sheet.isPicture else { throw DeskError("图片没有可直接修改的文字。请用“转 Word”或“填写签名”。") }
        guard sheet.notes.isEmpty else { throw DeskError("本页已有签注。请先导出副本，再编辑原图文。") }
        let snapshot = try InputSnapshot([sheet])
        let original = try PDFEngine.openPDF(sheet.source)
        guard !original.isEncrypted, (0..<original.pageCount).contains(sheet.index),
              let source = original.page(at:sheet.index),
              !source.annotations.contains(where:{ $0.type == "Widget" }) else {
            throw DeskError("请使用未加密且不含表单字段的 PDF 页面。")
        }
        let work = try Scratch()
        var keep = false
        defer { if !keep { work.clean() } }
        let url = work.url("page.pdf")
        try LocalPDF.assemble([sheet],to:url)
        guard ExportJob.bytes(url) <= 180_000_000 else { throw DeskError("单页过大，请先压缩 PDF。") }
        let pdf = try PDFEngine.openPDF(url)
        guard pdf.pageCount == 1, let page = pdf.page(at:0) else { throw Self.unsupported }
        defer { withExtendedLifetime(pdf) {} }
        let transform = page.transform(for:.cropBox)
        let visible = PDFEngine.visibleSize(page)
        let media = page.bounds(for:.mediaBox)
        let clip = sheet.crop
        let canvas = CGSize(width:visible.width*clip.width,height:visible.height*clip.height)
        guard Self.bounds.contains(clip), min(canvas.width,canvas.height) >= 1,
              max(visible.width,visible.height) <= 14400, !media.isEmpty else { throw Self.unsupported }
        let pieces = try Self.inspect(url,transform:transform,full:visible,crop:clip)
        self.pieces = pieces
        self.items = Self.group(pieces)
        try snapshot.validate()
        self.scratch = work
        self.pageID = sheet.id
        self.snapshot = snapshot
        isolated = url
        self.media = media
        toView = transform
        full = visible
        crop = clip
        size = canvas
        keep = true
    }
    deinit { scratch.clean() }

    private static func inspect(_ url:URL,transform:CGAffineTransform,full:CGSize,crop:CGRect) throws -> [Item] {
        let work = try Scratch()
        defer { work.clean() }
        let path = work.url("selection.json")
        let objects:[Raw]
        do {
            try LocalPDF.run(["list",url.path],output:path,helper:.editor,strict:true)
            guard ExportJob.bytes(path) <= 20_000_000 else { throw unsupported }
            objects = try JSONDecoder().decode([Raw].self,from:Data(contentsOf:path,options:.mappedIfSafe))
        } catch is CancellationError { throw CancellationError() }
          catch { throw unsupported }
        var ids = Set<Int>()
        var result = [Item]()
        // A form's own bounds do not account for later opaque artwork. The
        // isolated page already includes rotation, but not the editor's crop.
        let checkInk=objects.contains { $0.container != nil && $0.text != nil }
        let ink=checkInk ? try? VisibleInk(Sheet(source:url)) : nil
        try Task.checkCancellation()
        for obj in objects {
            guard ids.insert(obj.id).inserted else { throw unsupported }
            let sourceBox = CGRect(x:obj.l,y:obj.b,width:obj.r-obj.l,height:obj.t-obj.b)
            let rect = sourceBox.applying(transform)
            let normalized = CGRect(x:rect.minX/full.width,y:1-rect.maxY/full.height,
                                    width:rect.width/full.width,height:rect.height/full.height)
            guard min(rect.width,rect.height) > 0.1,
                  crop.insetBy(dx:-0.00001,dy:-0.00001).contains(normalized) else { continue }
            let visible = normalized.intersection(crop)
            let box = CGRect(x:(visible.minX-crop.minX)/crop.width,y:(visible.minY-crop.minY)/crop.height,
                             width:visible.width/crop.width,height:visible.height/crop.height)
            let text = obj.text.map { ChineseText.readable($0).trimmingCharacters(in:.whitespacesAndNewlines) }
            if let text, text.isEmpty { continue }
            if obj.container != nil,text != nil,ink?.contains(normalized) != true { continue }
            let font = (obj.font ?? "").split(separator:"+").last.map(String.init) ?? ""
            var limit=Sheet.full
            if let clip=obj.clip {
                guard clip.count==4,clip[2]>clip[0],clip[3]>clip[1],obj.container != nil else { throw unsupported }
                let region=CGRect(x:clip[0],y:clip[1],width:clip[2]-clip[0],height:clip[3]-clip[1]).applying(transform)
                limit=CGRect(x:(region.minX/full.width-crop.minX)/crop.width,
                             y:(1-region.maxY/full.height-crop.minY)/crop.height,
                             width:region.width/full.width/crop.width,height:region.height/full.height/crop.height)
                    .intersection(Sheet.full)
                guard !limit.isEmpty,limit.insetBy(dx:-0.00001,dy:-0.00001).contains(box) else { continue }
            }
            let image:ImagePlacement?
            if let name = obj.image, let c = obj.c, let d = obj.d, text == nil {
                let matrix = CGAffineTransform(a:obj.a,b:obj.s,c:c,d:d,tx:0,ty:0)
                image = ImagePlacement(name:name,matrix:matrix.concatenating(transform),through:obj.path ?? [])
            } else { image = nil }
            result.append(Item(id:obj.id,indices:[obj.id],sourceBox:sourceBox,text:text,box:box,movable:obj.movable,font:font,
                               rgba:obj.rgb ?? [],angle:atan2(obj.s,obj.a),
                               pointSize:obj.em ?? 0,baseline:CGPoint(x:obj.x ?? 0,y:obj.y ?? 0),image:image,
                               container:obj.container,limit:limit))
        }
        return result
    }
    // A word often spans separate text operations, especially in CJK PDFs.
    // Merge only consecutive, close, aligned fragments of the same style.
    private static func group(_ pieces:[Item]) -> [Item] {
        var output = [Item]()
        for piece in pieces {
            guard let last = output.last, let a = last.text, let b = piece.text,
                  last.container==piece.container,last.limit==piece.limit,
                  piece.font == last.font, piece.rgba == last.rgba,
                  abs(piece.pointSize-last.pointSize) <= max(0.25,piece.pointSize*0.02),
                  abs(last.angle) < 0.001, abs(piece.angle) < 0.001,
                  last.indices.count < 256, a.utf16.count + b.utf16.count < 512,
                  last.indices.last == piece.id-1 else { output.append(piece); continue }
            let x = last.sourceBox, y = piece.sourceBox
            let height = max(x.height,y.height)
            let gap = y.minX-x.maxX
            // A full-width stop can occupy a tiny ink box below the
            // midline and be the only glyph in a text-show operation.
            let em = piece.pointSize
            let punctuation = em > 0 && abs(last.baseline.y-piece.baseline.y) <= 0.025*em &&
                (b.allSatisfy(\.isPunctuation) || a.last?.isPunctuation == true) &&
                gap >= -0.12*em && gap < 0.96*em && piece.baseline.x-x.maxX < 0.84*em
            let adjacent = min(x.height,y.height) >= height*0.5 && abs(x.midY-y.midY) < height*0.24 &&
                gap >= -height*0.12 && gap < height*0.60
            guard adjacent || punctuation else { output.append(piece); continue }
            let separator = !punctuation && gap > height*0.27 ? " " : ""
            output[output.count-1] = Item(id:last.id,indices:last.indices+piece.indices,
                sourceBox:x.union(y),text:a+separator+b,box:last.box.union(piece.box),
                movable:last.movable && piece.movable,font:last.font,rgba:last.rgba,angle:last.angle,
                pointSize:last.pointSize,baseline:last.baseline,container:last.container,limit:last.limit)
        }
        return output
    }
    func illustration(for id:Int) throws -> CGImage {
        try snapshot.validate()
        try Task.checkCancellation()
        guard let placement = items.first(where:{ $0.id == id })?.image,
              let raw = PDFImages.embedded(placement.path,in:isolated) else {
            throw DeskError("此图使用复杂的颜色、蒙版或变形。可直接替换图片。")
        }
        let image = try placement.orient(raw)
        try snapshot.validate()
        try Task.checkCancellation()
        return image
    }
    func paragraph(_ span:TextSpan) throws -> ParagraphRegion {
        guard span.page == pageID else { throw DeskError("当前页面已变化，请重新选择。") }
        let frame = displayed(Self.bounds).applying(toView.inverted())
        return try ParagraphRegion(span:span,items:items,crop:crop,viewport:frame) {
            coordinates($0.applying(toView))
        }
    }
    func pick(_ location:CGPoint) -> Item? {
        items.filter { $0.box.contains(location) }.min {
            let a = $0.box.width*$0.box.height, b = $1.box.width*$1.box.height
            return a == b ? $0.id > $1.id : a < b
        }
    }

    private func displayed(_ box:CGRect) -> CGRect {
        CGRect(x:(crop.minX+box.minX*crop.width)*full.width,
               y:(1-crop.minY-box.maxY*crop.height)*full.height,
               width:box.width*size.width,height:box.height*size.height)
    }
    private func coordinates(_ box:CGRect) -> CGRect {
        CGRect(x:(box.minX/full.width-crop.minX)/crop.width,
               y:((1-box.maxY/full.height)-crop.minY)/crop.height,
               width:box.width/size.width,height:box.height/size.height)
    }
    func transformed(_ item:Item,dx:CGFloat,dy:CGFloat,scale:CGFloat,turns:Int) throws -> (CGRect,CGAffineTransform) {
        guard item.movable, dx.isFinite,dy.isFinite,(0.05...10).contains(scale),(-4...4).contains(turns) else {
            throw DeskError("当前文字块不能单独移动或缩放。")
        }
        let original = displayed(item.box)
        let edit = CGAffineTransform(translationX:original.midX+dx*size.width,y:original.midY-dy*size.height)
            .rotated(by:-CGFloat(turns)*(.pi/2)).scaledBy(x:scale,y:scale)
            .translatedBy(x:-original.midX,y:-original.midY)
        let target = coordinates(original.applying(edit))
        guard item.limit.insetBy(dx:-0.00001,dy:-0.00001).contains(target),
              min(target.width*size.width,target.height*size.height) > 0.2 else {
            throw DeskError(item.container==nil ? "超出页面边界。请先移到页内或缩小。" : "超出拼版边界。请移到本格内或缩小。")
        }
        return (target,toView.concatenating(edit).concatenating(toView.inverted()))
    }

    func write(_ change:Change,for id:Int,to output:URL) throws {
        guard let original = items.first(where:{$0.id == id}), try FileStamp(output) == nil else {
            throw DeskError("原页或导出位置已改变，请重新选择。")
        }
        try snapshot.validate()
        let item:Item
        if case .paragraph(let region,_) = change {
            guard region.item.id == id, try paragraph(region.span) == region else { throw mismatch }
            item = region.item
        } else { item = original }
        let work = try Scratch()
        defer { work.clean() }
        let path = work.url("checked.pdf")
        var args = ["erase",isolated.path,item.indices.map(String.init).joined(separator:","),path.path]
        var destination:CGRect?
        switch change {
        case .remove: break
        case .transform(let dx,let dy,let scale,let turns):
            let (box,m) = try transformed(item,dx:dx,dy:dy,scale:scale,turns:turns)
            destination = box
            args[0] = "transform"
            args += [m.a,m.b,m.c,m.d,m.tx,m.ty].map { String(Double($0)) }
        case .image, .text, .paragraph:
            let overlay = work.url("paint.pdf")
            try paint([(item,change)],to:overlay)
            args[0] = "replace"
            args.append(overlay.path)
            destination = item.box
        case .illustration(let edit):
            let overlay = work.url("illustration.pdf")
            let result = try edit.render(illustration(for:id),in:item.box)
            let visible = displayed(result.frame)
            var bounds = media
            guard min(visible.width,visible.height) >= 0.2,
                  let ctx = CGContext(overlay as CFURL,mediaBox:&bounds,nil) else {
                throw DeskError("请扩大插图选区。")
            }
            ctx.beginPDFPage(nil)
            ctx.concatenate(toView.inverted())
            ctx.draw(result.image,in:visible)
            ctx.endPDFPage()
            ctx.closePDF()
            try Task.checkCancellation()
            destination = result.frame
            args[0] = "replace"
            args.append(overlay.path)
        }
        try LocalPDF.run(args,helper:.editor,strict:true)
        try LocalPDF.run(["--check",path.path],strict:true)
        try verify(path,item:item,change:change,destination:destination)
        try snapshot.validate()
        try Task.checkCancellation()
        try FileManager.default.moveItem(at:path,to:output)
    }

    /// One auxiliary page per new run, one pass over the original content
    /// stream. Keep user text out of process arguments and diagnostics.
    func write(replacements:[Int:String],to output:URL) throws {
        guard !replacements.isEmpty, replacements.count <= 256 else {
            throw DeskError("单页修改对象过多，请分次处理。")
        }
        let edits = items.compactMap { item -> (Item,Change)? in
            guard let text = replacements[item.id] else { return nil }
            return (item,.text(text,.original))
        }
        let ids = edits.map { $0.0.indices.map(String.init).joined(separator:",") }.joined(separator:";")
        guard edits.count == replacements.count, ids.utf8.count <= 60_000,
              try FileStamp(output) == nil else { throw Self.unsupported }
        try snapshot.validate()
        let work = try Scratch()
        defer { work.clean() }
        let overlay = work.url("paint.pdf"), path = work.url("checked.pdf")
        try paint(edits,to:overlay)
        try LocalPDF.run(["batch",isolated.path,ids,path.path,overlay.path],helper:.editor,strict:true)
        try LocalPDF.run(["--check",path.path],strict:true)
        try verifyText(path,replacements:replacements)
        try snapshot.validate()
        try Task.checkCancellation()
        try FileManager.default.moveItem(at:path,to:output)
    }

    /// A temporary, pixel-only comparison of the *same* cropped sheet before
    /// and after omitting selected text. No edited PDF leaves the private folder.
    func proofOmitting(_ proposed:[Item]) throws -> (CGImage,CGImage) {
        let ids = Set(proposed.flatMap(\.indices)).sorted()
        guard !ids.isEmpty, ids.count <= 512, proposed.allSatisfy({$0.text != nil}),
              let doc = PDFDocument(url:isolated), let page = doc.page(at:0), page.annotations.isEmpty else { throw Self.unsupported }
        defer { withExtendedLifetime(doc) {} }
        try snapshot.validate()
        let temp = try Scratch()
        defer { temp.clean() }
        let proof = temp.url("omitted.pdf")
        try LocalPDF.run(["erase",isolated.path,ids.map(String.init).joined(separator:","),proof.path],helper:.editor,strict:true)
        let factor = 2048 / max(size.width,size.height)
        let pixels = CGSize(width:max(1,(size.width*factor).rounded()),height:max(1,(size.height*factor).rounded()))
        func draw(_ url:URL) throws -> CGImage {
            try Task.checkCancellation()
            var page = Sheet(source:url)
            page.crop = crop
            return try PDFEngine.raster(page,size:pixels,fill:false,alpha:false)
        }
        let pair = try (draw(isolated),draw(proof))
        try snapshot.validate()
        return pair
    }
}

private extension EditableContent {
    func paint(_ edits:[(Item,Change)],to path:URL) throws {
        let work = try Scratch()
        defer { work.clean() }
        let tmp = work.url("replacement.pdf")
        var bounds = media
        guard let ctx = CGContext(tmp as CFURL,mediaBox:&bounds,nil) else { throw Self.unsupported }
        var preserve = Set<Unicode.Scalar>()
        do {
            defer { ctx.closePDF() }
            for (item,change) in edits {
                try Task.checkCancellation()
                ctx.beginPDFPage(nil)
                defer { ctx.endPDFPage() }
                try draw(change,at:item,in:ctx,preserve:&preserve)
            }
        }
        try ChineseText.finish(tmp,to:path,verbatim:preserve)
    }
    func draw(_ change:Change,at item:Item,in ctx:CGContext,preserve:inout Set<Unicode.Scalar>) throws {
        let visible = displayed(item.box)
        switch change {
        case let .paragraph(region,edit):
            let plan = try ParagraphPlan(region:region,edit:edit)
            preserve.formUnion(ChineseText.radicals(edit.value))
            plan.draw(in:ctx)
        case let .text(raw,ink):
            let value = raw.trimmingCharacters(in:.whitespacesAndNewlines)
            guard item.text != nil && item.horizontal && !value.isEmpty && value.utf16.count <= 1024 &&
                  !value.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
            else { throw DeskError("请输入单行文字。斜排文字暂不支持改写。") }
            preserve.formUnion(ChineseText.radicals(value))
            let box = visible.applying(toView.inverted())
            let sideways = abs(sin(item.angle)) > 0.5
            let width = sideways ? box.height : box.width, height = sideways ? box.width : box.height
            let bold = item.font.localizedCaseInsensitiveContains("bold")
            let font = DocumentFont.named(item.font,at:64,bold:bold) ?? NSFont.systemFont(ofSize:64,weight:bold ? .bold:.regular)
            let line = CTLineCreateWithAttributedString(NSAttributedString(string:value,attributes:[
                .font:font,.foregroundColor:ink.color(for:item)
            ]))
            let glyphs = CTLineGetBoundsWithOptions(line,.useGlyphPathBounds)
            guard !glyphs.isEmpty else { throw DeskError("此字体无法显示输入的文字。") }
            let ratio = min(width/glyphs.width,height/glyphs.height)
            guard ratio > 0, ratio.isFinite, ratio*glyphs.height >= height*0.18 else {
                throw DeskError("文字过长，请精简后重试。")
            }
            ctx.translateBy(x:box.midX,y:box.midY)
            ctx.rotate(by:item.angle)
            ctx.scaleBy(x:ratio,y:ratio)
            ctx.textMatrix = .identity
            ctx.textPosition = CGPoint(x:-width/(2*ratio)-glyphs.minX,y:-glyphs.midY)
            CTLineDraw(line,ctx)
        case .image(let data):
            guard item.text == nil, data.count <= 150_000_000,
                  let src = CGImageSourceCreateWithData(data as CFData,nil),
                  let image = CGImageSourceCreateThumbnailAtIndex(src,0,[
                    kCGImageSourceCreateThumbnailFromImageAlways:true,
                    kCGImageSourceCreateThumbnailWithTransform:true,
                    kCGImageSourceThumbnailMaxPixelSize:4800
                  ] as CFDictionary), CGImageSourceGetStatusAtIndex(src,0) == .statusComplete
            else { throw DeskError("无法读取替换图片，请使用完整的 JPG 或 PNG。") }
            let k = min(visible.width/CGFloat(image.width),visible.height/CGFloat(image.height))
            let w = k*CGFloat(image.width), h = k*CGFloat(image.height)
            ctx.concatenate(toView.inverted())
            ctx.interpolationQuality = .high
            ctx.draw(image,in:CGRect(x:visible.midX-w/2,y:visible.midY-h/2,width:w,height:h))
        default: throw Self.unsupported
        }
    }

    var mismatch: DeskError { DeskError("修改可能影响其他内容，已保留原页。可试用“填写签名”。") }
    func verifiedPage(_ url:URL) throws -> (PDFDocument,[Item]) {
        let document = try PDFEngine.openPDF(url)
        guard document.pageCount == 1, let page = document.page(at:0),
              page.bounds(for:.mediaBox) == media, PDFEngine.visibleSize(page) == full,
              page.transform(for:.cropBox) == toView else { throw mismatch }
        return (document,try Self.inspect(url,transform:toView,full:full,crop:crop))
    }
    func same(_ a:CGRect,_ b:CGRect) -> Bool {
        abs(a.minX-b.minX)+abs(a.minY-b.minY)+abs(a.width-b.width)+abs(a.height-b.height) < 0.002
    }
    func letters(_ s:String?) -> String? {
        s.map { ChineseText.readable($0).filter { !$0.isWhitespace } }
    }
    func wholePage(_ box:CGRect) -> CGRect {
        CGRect(x:crop.minX+box.minX*crop.width,y:crop.minY+box.minY*crop.height,
               width:box.width*crop.width,height:box.height*crop.height)
    }

    func verifyText(_ url:URL,replacements:[Int:String]) throws {
        let (document,after) = try verifiedPage(url)
        let plain = letters(document.string) ?? ""
        var read = 0, allowed = [CGRect]()
        let byID = Dictionary(uniqueKeysWithValues:items.map { ($0.id,$0) })
        var skip = 0
        for old in pieces {
            if skip > 0 { skip -= 1; continue }
            guard read < after.count else { throw mismatch }
            if let text = letters(replacements[old.id]), let item = byID[old.id] {
                guard !text.isEmpty && plain.contains(text) else { throw mismatch }
                var received = ""
                while received != text {
                    guard read < after.count, let fragment = letters(after[read].text),
                          item.box.insetBy(dx:-2/size.width,dy:-2/size.height).contains(after[read].box)
                    else { throw mismatch }
                    received += fragment
                    guard text.hasPrefix(received) else { throw mismatch }
                    read += 1
                }
                skip = item.indices.count-1
                allowed.append(wholePage(item.box))
            } else {
                guard same(old.box,after[read].box), letters(old.text) == letters(after[read].text) else { throw mismatch }
                read += 1
            }
        }
        guard skip == 0, read == after.count, allowed.count == replacements.count else { throw mismatch }
        try Self.checkPixels(before:isolated,after:url,size:full,allowed:allowed,error:mismatch)
    }

    func verify(_ url:URL,item:Item,change:Change,destination:CGRect?) throws {
        let (document,after) = try verifiedPage(url)
        let active = Set(item.indices)
        let expected = pieces.filter { !active.contains($0.id) }
        var other = after
        let first = pieces.firstIndex(where:{$0.id == item.id}) ?? -1
        guard first >= 0, first <= other.count, other.count >= expected.count else { throw mismatch }
        let replaced = first..<(first+other.count-expected.count)
        switch change {
        case .remove:
            guard after.count == expected.count else { throw mismatch }
        case .transform:
            let changed = other.filter { active.contains($0.id) }
            let frame = changed.reduce(CGRect.null) { $0.union($1.box) }
            guard let destination, changed.count == item.indices.count, same(frame,destination),
                  letters(changed.compactMap(\.text).joined()) == letters(item.text ?? "") else { throw mismatch }
            other.removeAll { active.contains($0.id) }
        case .paragraph(_,let edit):
            let slack = item.box.insetBy(dx:-1/size.width,dy:-1/size.height)
            guard let text = letters(edit.value), !text.isEmpty,
                  letters(document.string)?.contains(text) == true,
                  other[replaced].allSatisfy({ $0.text != nil && slack.contains($0.box) }),
                  letters(other[replaced].compactMap(\.text).joined()) == text else {
                throw DeskError("重排后文字或位置无法核对，已保留原页。请换用其他字体或缩小字号。")
            }
            other.removeSubrange(replaced)
        case .text(let value,_):
            guard let text = letters(value), letters(document.string)?.contains(text) == true,
                  letters(other[replaced].compactMap(\.text).joined()) == text else {
                throw DeskError("无法验证新文字，请换用其他字符。")
            }
            other.removeSubrange(replaced)
        case .image:
            guard replaced.count == 1, let image = other[replaced].first, image.text == nil,
                  item.box.insetBy(dx:-0.0001,dy:-0.0001).contains(image.box) else { throw mismatch }
            other.removeSubrange(replaced)
        case .illustration:
            guard replaced.count == 1, let image = other[replaced].first, image.image != nil,
                  image.text == nil, let destination, same(image.box,destination) else { throw mismatch }
            other.removeSubrange(replaced)
        }
        guard other.count == expected.count else { throw mismatch }
        for (a,b) in zip(expected,other) {
            guard same(a.box,b.box) && letters(a.text) == letters(b.text) else { throw mismatch }
        }
        let area = [item.box,destination].compactMap { $0 }.map(wholePage)
        try Self.checkPixels(before:isolated,after:url,size:full,allowed:area,error:mismatch)
    }

    // Grid snapshots catch accidental color, clipping or positioning changes to
    // paths and background artwork that do not appear in the glyph inventory.
    static func checkPixels(before:URL,after:URL,size:CGSize,allowed:[CGRect],error:DeskError) throws {
        let ratio = 1600 / max(size.width,size.height)
        let w = max(1,Int((size.width*ratio).rounded())), h = max(1,Int((size.height*ratio).rounded()))
        let grid = CGSize(width:w,height:h)
        let frames = allowed.map {
            CGRect(x:$0.minX*CGFloat(w),y:$0.minY*CGFloat(h),width:$0.width*CGFloat(w),height:$0.height*CGFloat(h))
                .insetBy(dx:-5,dy:-5)
        }
        let a = try PDFEngine.raster(Sheet(source:before),size:grid,fill:false,alpha:false)
        let b = try PDFEngine.raster(Sheet(source:after),size:grid,fill:false,alpha:false)
        guard a.bitsPerPixel == 32 && b.bitsPerPixel == 32, let original = a.dataProvider?.data,
              let edited = b.dataProvider?.data, let p = CFDataGetBytePtr(original), let q = CFDataGetBytePtr(edited)
        else { throw error }
        defer { withExtendedLifetime((original,edited)) {} }
        for y in 0..<h {
            if y % 128 == 0 { try Task.checkCancellation() }
            let x1 = p.advanced(by:y*a.bytesPerRow), x2 = q.advanced(by:y*b.bytesPerRow)
            if memcmp(x1,x2,w*4) == 0 { continue }
            for x in 0..<w {
                let i = x*4
                if x1[i] == x2[i] && x1[i+1] == x2[i+1] && x1[i+2] == x2[i+2] { continue }
                guard frames.contains(where:{$0.contains(CGPoint(x:x,y:y))}) else { throw error }
            }
        }
    }
}

extension EditableContent.Ink {
    func color(for item:EditableContent.Item) -> NSColor {
        switch self {
        case .original where item.rgba.count == 4:
            let c = item.rgba.map { CGFloat(max(0,min($0,255)))/255 }
            return NSColor(srgbRed:c[0],green:c[1],blue:c[2],alpha:c[3])
        case .original,.black: return .black
        case .red: return NoteColor.red.value
        case .blue: return NoteColor.blue.value
        }
    }
}
