import SwiftUI

private actor ExcerptLoader {
    static let shared=ExcerptLoader()
    static let catalog=ExcerptLoader()
    func index(_ pages:[Sheet]) throws -> ReviewIndex { try ReviewIndex(pages) }
    func page(_ page:Sheet) throws -> [Excerpt] {
        try Task.checkCancellation()
        return try autoreleasepool { try Excerpt.read(page) }
    }
}

struct ExcerptControls:View {
    @EnvironmentObject private var desk:Desk
    let page:Sheet
    @LocalState private var loaded:(RenderRequest,[Excerpt])?
    @LocalState private var issue:String?
    @LocalState private var indexIssue:String?
    @LocalState private var showingList=false
    private var settings:ExcerptOptions { desk.options.excerpts }
    private var key:RenderRequest { RenderRequest(pages:[page]) }
    private var filtered:[Excerpt] {
        guard loaded?.0==key else { return [] }
        return loaded?.1.filter(settings.filter.includes) ?? []
    }
    private var active:Int { filtered.firstIndex { $0.id==desk.excerptFocus?.id } ?? 0 }
    private func next(_ offset:Int) {
        if desk.reviewIndex != nil { desk.stepReview(offset); return }
        let entries=filtered
        guard !entries.isEmpty else { desk.excerptFocus=nil; return }
        desk.excerptFocus=entries[(active+offset+entries.count)%entries.count]
    }
    @ViewBuilder private var navigator:some View {
        let summary=desk.reviewIndex
        let count=summary?.matching(settings.filter).count ?? filtered.count
        let position=summary?.position(desk.excerptFocus?.id,in:settings.filter)
        if count>0 {
            HStack(spacing:3) {
                if let summary {
                    Button { showingList.toggle() } label: {
                        Label(position.map { "\($0+1) / \(count)" } ?? "\(count) 处",systemImage:"list.bullet")
                            .font(.callout.weight(.medium)).foregroundStyle(Color.linkInk).monospacedDigit()
                    }.buttonStyle(.plain).help("批注目录 · 搜索备注").accessibilityLabel("批注目录")
                        .popover(isPresented:$showingList,arrowEdge:.leading) {
                            ReviewList(catalog:summary,filter:settings.filter).environmentObject(desk)
                        }
                } else {
                    Text("本页  \(active+1) / \(count)").font(.callout).monospacedDigit()
                }
                Spacer()
                IconButton("chevron.up","上一处") { next(-1) }.disabled(count==1 && (summary==nil || position != nil))
                IconButton("chevron.down","下一处") { next(1) }.disabled(count==1 && (summary==nil || position != nil))
            }
        }
    }
    var body:some View {
        VStack(alignment:.leading,spacing:11) {
            Picker("摘录格式",selection:$desk.options.excerpts.format) {
                ForEach(ExcerptOptions.Format.allCases,id:\.self) { Text($0.title).tag($0) }
            }.pickerStyle(.segmented).labelsHidden()
            Picker("筛选",selection:$desk.options.excerpts.filter) {
                ForEach(ExcerptOptions.Filter.allCases,id:\.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented).labelsHidden()
            if settings.format == .docx {
                Toggle("附上标记截图",isOn:$desk.options.excerpts.pictures)
                    .help("按行截取标记范围。无法确认原文时自动附图。")
            }
            Toggle(settings.format == .xlsx ? "附批注人和时间":"附批注人",isOn:$desk.options.excerpts.credit)
                .help("仅本次导出。拖入设置不会记住此选项。")
            if !desk.history.isEmpty {
                let pixels=desk.options.clipToPixels || desk.pages.contains(where:\.covered)
                Button { desk.saveReviewedPDF() } label: {
                    Label(pixels ? "另存整份图片 PDF":"另存整份 PDF",systemImage:"doc.badge.arrow.up")
                }.buttonStyle(.link)
                    .help(pixels ? "导出全部页面为图片，不保留可编辑的批注和备注" : "包含全部页面和标注，不受摘录页码和筛选影响")
            }
            Divider()
            navigator
            if let indexIssue { Text(indexIssue).font(.caption).foregroundStyle(.secondary) }
            if let issue { Text(issue).font(.callout).foregroundStyle(Color.dim) }
            else if loaded?.0 != key { ProgressView().controlSize(.small) }
            else if filtered.isEmpty {
                Text(page.covered ? "已遮盖，本页不摘录" : "本页没有匹配的批注")
                    .font(.callout).foregroundStyle(Color.dim)
                if !page.covered {
                    Button("添加标注…") {
                        desk.changeTool(.annotate)
                        desk.brush.kind = .highlight
                        desk.brush.color = .gold
                    }.buttonStyle(.link)
                }
            } else {
                let entries=filtered
                let index=active
                let entry=entries[index]
                VStack(alignment:.leading,spacing:4) {
                    HStack(spacing:0) {
                        Text(entry.title).font(.callout.weight(.medium)).foregroundStyle(Color.linkInk)
                        Spacer()
                        if let local=page.notes.first(where:{ $0.id==entry.id.local }) {
                            IconButton("pencil","编辑批注…") { desk.editComment(local) }
                            IconButton("trash","移除批注") { desk.removeNote(local.id) }
                        } else if entry.target != nil {
                            IconButton("pencil","编辑批注…") { desk.editImported(entry) }
                            IconButton("trash","移除批注") { desk.updateImported(entry,text:nil) }
                        }
                        if !entry.quote.isEmpty || !entry.comment.isEmpty {
                            IconButton("doc.on.doc","拷贝摘录和备注") { desk.copyExcerpt(entry) }
                        }
                    }
                    if !entry.bodyText.isEmpty {
                        Text(verbatim:entry.bodyText).lineLimit(4).textSelection(.enabled)
                    }
                    if !entry.comment.isEmpty {
                        Text(verbatim:entry.comment).font(.callout).foregroundStyle(Color.dim).lineLimit(4)
                            .textSelection(.enabled)
                    }
                    if settings.credit && !entry.author.isEmpty {
                        Text(verbatim:entry.author).font(.caption).lineLimit(1).foregroundStyle(Color.dim)
                    }
                }.padding(.horizontal,10).padding(.top,4).padding(.bottom,10)
                    .background(Color.pale,in:RoundedRectangle(cornerRadius:10))
            }
        }
        .onChange(of:settings.filter) { desk.excerptFocus=filtered.first }
        .task(id:desk.reviewPagesToken) {
            let token=desk.reviewPagesToken
            guard desk.reviewIndex==nil else { return }
            indexIssue=nil
            do {
                let catalog=try await ExcerptLoader.catalog.index(desk.pages)
                try Task.checkCancellation()
                guard desk.tool == .highlights,token==desk.reviewPagesToken else { return }
                desk.reviewIndex=catalog
            } catch {
                if !Task.isCancelled { indexIssue="仅预览本页。"+error.localizedDescription }
            }
        }
        .task(id:key) {
            let request=key
            loaded=nil
            issue=nil
            do {
                let values=try await ExcerptLoader.shared.page(page)
                try Task.checkCancellation()
                guard desk.tool == .highlights,desk.current?.id==page.id else { return }
                loaded=(request,values)
                let selected=values.filter(desk.options.excerpts.filter.includes)
                desk.excerptFocus=selected.first { $0.id==desk.excerptFocus?.id } ??
                    selected.first { $0.id.local != nil && $0.id.local==desk.activeNote } ?? selected.first
            } catch {
                if !Task.isCancelled { issue=error.localizedDescription }
            }
        }
    }
}

struct ExcerptFocus:View {
    @EnvironmentObject private var desk:Desk
    let page:Sheet
    var body:some View {
        let crop=page.crop
        GeometryReader { proxy in
            Canvas { ctx,size in
                guard let entry=desk.excerptFocus,entry.id.page==page.id else { return }
                for region in entry.regions {
                    let box=CGRect(x:(region.minX-crop.minX)*size.width/crop.width,
                                   y:(region.minY-crop.minY)*size.height/crop.height,
                                   width:region.width*size.width/crop.width,height:region.height*size.height/crop.height)
                    let path=Path(roundedRect:box.insetBy(dx:-3,dy:-3),cornerRadius:3)
                    ctx.stroke(path,with:.color(.white.opacity(0.8)),lineWidth:3)
                    ctx.stroke(path,with:.color(Color.brand),lineWidth:1.5)
                }
            }.contentShape(Rectangle()).onTapGesture { point in
                let size=proxy.size
                guard desk.current?.id==page.id,size.width>0,size.height>0 else { return }
                let sx=crop.width/size.width,sy=crop.height/size.height
                desk.pickReview(at:.init(x:crop.minX+point.x*sx,y:crop.minY+point.y*sy),
                                tolerance:.init(width:5*sx,height:5*sy))
            }
        }
    }
}
