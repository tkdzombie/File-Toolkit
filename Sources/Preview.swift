import SwiftUI

struct RenderRequest: Equatable {
    let pages: [Sheet]
    var pixels = 1800
    var paper = PaperSize.original
    var margin: CGFloat = 0
    var join = JoinMode.separate
    var gap: CGFloat = 0
    var mark: MarkOptions? = nil
    var position = 1
    var total = 1
    var layout: LayoutOptions?
    var scan: ScanOptions?
    var photo: PhotoOptions?
    var cutout: CutoutOptions?
    var cards: CardOptions?
    var visual: DocumentPair?
    var tolerance = 24
    var delivery: DeliveryRendering?

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.delivery == rhs.delivery && lhs.tolerance == rhs.tolerance && lhs.visual?.leftName == rhs.visual?.leftName &&
        lhs.visual?.rightName == rhs.visual?.rightName && lhs.visual?.left.first?.id == rhs.visual?.left.first?.id &&
        lhs.cards == rhs.cards && lhs.cutout == rhs.cutout && lhs.photo == rhs.photo && lhs.scan == rhs.scan && lhs.layout == rhs.layout && lhs.pixels == rhs.pixels && lhs.paper == rhs.paper && lhs.margin == rhs.margin &&
        lhs.mark == rhs.mark && lhs.position == rhs.position && lhs.total == rhs.total &&
        lhs.join == rhs.join && lhs.gap == rhs.gap && lhs.pages.elementsEqual(rhs.pages) {
            $0.id == $1.id && $0.turns == $1.turns && $0.crop == $1.crop && $0.notes == $1.notes &&
            (lhs.scan == nil || $0.quad == $1.quad) && (lhs.cutout == nil || $0.maskEdits == $1.maskEdits)
        }
    }
    func render() throws -> NSImage {
        try Task.checkCancellation()
        let inputs = try InputSnapshot(pages)
        let image = try renderPages()
        try Task.checkCancellation()
        try inputs.validate()
        return image
    }
    private func renderPages() throws -> NSImage {
        guard let first = pages.first else { throw DeskError("请检查导出页码。") }
        if let delivery { return try delivery.render(self) }
        if let scan { return try ScanEngine.preview(first, options: scan, pixels: pixels) }
        if let cutout {
            let cg = try CutoutEngine.image(first,options:cutout,maxPixels:pixels)
            return NSImage(cgImage:cg,size:CGSize(width:cg.width,height:cg.height))
        }
        if layout != nil || cards != nil || visual != nil {
            let temp = try Scratch()
            defer { temp.clean() }
            let preview = temp.url("preview.pdf")
            if let visual { try VisualComparison.write(visual,to:preview,tolerance:tolerance,only:position-1) }
            else if let cards { try cards.write(pages,to:preview,only:position-1) }
            else if let layout { try layout.write(pages, to: preview, only: position - 1) }
            return try PDFEngine.preview(Sheet(source: preview), maxPixels: pixels)
        }
        if mark == nil && join == .separate && (!first.isPicture || (paper == .original && margin == 0)) {
            return try PDFEngine.preview(first, maxPixels: pixels)
        }
        let fm = FileManager.default
        let path = fm.temporaryDirectory.appendingPathComponent("FileToolkit-preview-\(UUID().uuidString).pdf")
        defer { try? fm.removeItem(at: path) }
        try PDFEngine.export(pages, to: path, paper: paper, margin: margin, join: join, gap: gap)
        try Task.checkCancellation()
        if let mark {
            let out = fm.temporaryDirectory.appendingPathComponent("FileToolkit-stamp-\(UUID().uuidString).pdf")
            defer { try? fm.removeItem(at: out) }
            try PDFEffects.mark(path,to:out,options:mark,previewIndex:position,previewTotal:total)
            return try PDFEngine.preview(Sheet(source: out), maxPixels: pixels)
        }
        return try PDFEngine.preview(Sheet(source: path), maxPixels: pixels)
    }
}

// Each document owns the two queues. Scrolling the page rail should not
// wait for a full-size page, and closing the document releases both.
final class PreviewSession: Sendable {
    private let pages = Renderer(megabytes: 56, count: 8)
    private let thumbnails = Renderer(megabytes: 12, count: 96)

    func frame(_ request: RenderRequest) async throws -> (NSImage,String?) {
        let worker = request.pixels <= 256 ? thumbnails : pages
        return try await worker.image(request)
    }
}

private actor Renderer {
    private final class Frame {
        let request: RenderRequest
        let image: NSImage
        init(_ request: RenderRequest, _ image: NSImage) {
            self.request = request
            self.image = image
        }
    }
    private let recent = NSCache<NSUUID, Frame>()

    init(megabytes: Int, count: Int) {
        recent.totalCostLimit = megabytes * 1024 * 1024
        recent.countLimit = count
    }

    func image(_ job: RenderRequest) async throws -> (NSImage,String?) {
        try Task.checkCancellation()
        let adjustable = job.delivery != nil || job.photo != nil || job.scan != nil ||
            job.layout != nil || job.visual != nil || job.cards != nil || job.join != .separate || job.mark != nil
        // Keep only ordinary, revision-bound pages. Never reuse a stamped
        // or assembled proof, or hold on to the source of a signature.
        let page = job.pages.first
        let key: NSUUID? = !adjustable && job.cutout == nil && job.pages.count == 1 &&
            page?.revision != nil && page?.notes.isEmpty == true ? page?.id as NSUUID? : nil
        if let key, let frame = recent.object(forKey: key), frame.request == job {
            _ = try InputSnapshot(job.pages)
            try Task.checkCancellation()
            return (frame.image, nil)
        }
        if job.cutout == nil {
            if job.pixels <= 256 { try await Task.sleep(for: .milliseconds(48)) }
            else if adjustable { try await Task.sleep(for: .milliseconds(job.photo != nil ? 265 : 155)) }
            else if page?.isPicture == true { try await Task.sleep(for: .milliseconds(22)) }
        }
        let result = try render(job)
        try Task.checkCancellation()
        if let key {
            let cost = Int(result.0.size.width * result.0.size.height) * 4
            if cost <= recent.totalCostLimit / 2 {
                recent.setObject(Frame(job, result.0), forKey: key, cost: cost)
            }
        }
        return result
    }

    private func render(_ job: RenderRequest) throws -> (NSImage,String?) {
        try autoreleasepool {
            try Task.checkCancellation()
            if let options = job.photo, let page = job.pages.first {
                let inputs = try InputSnapshot([page])
                let encoded = try PhotoEngine.encode(page, options:options)
                try Task.checkCancellation()
                let image = try encoded.preview()
                try inputs.validate()
                return (image, encoded.detail)
            }
            return (try job.render(),nil)
        }
    }
}

struct PreviewImage<Content: View>: View {
    let session: PreviewSession
    let request: RenderRequest
    @ViewBuilder var content: (NSImage) -> Content
    @LocalState private var loaded: NSImage?
    @LocalState private var info: String?
    @LocalState private var lastCutout: Sheet?
    @LocalState private var failure: String?
    private var small: Bool { request.pixels <= 256 }
    var body: some View {
        ZStack {
            if let loaded {
                content(loaded).overlay(alignment:.bottom) {
                    if let info {
                        Text(info).font(.callout.monospacedDigit()).foregroundStyle(.white)
                            .padding(.vertical,5).padding(.horizontal,10).background(.black.opacity(0.72),in:Capsule())
                            .padding(.bottom,5).allowsHitTesting(false)
                    }
                }
            }
            else if let failure {
                if small { Image(systemName: "exclamationmark.triangle").help(failure) }
                else { Text(failure).font(.body).multilineTextAlignment(.center).foregroundStyle(Color.dim).padding() }
            } else { ProgressView().controlSize(.small) }
        }
        .task(id: request) {
            if request.cutout == nil || lastCutout?.id != request.pages.first?.id ||
                lastCutout?.turns != request.pages.first?.turns || lastCutout?.notes != request.pages.first?.notes ||
                lastCutout?.crop != request.pages.first?.crop { loaded = nil }
            failure = nil
            do {
                let result = try await session.frame(request)
                try Task.checkCancellation()
                loaded = result.0
                info = result.1
                lastCutout = request.cutout == nil ? nil : request.pages.first
            } catch {
                if !Task.isCancelled { loaded = nil; lastCutout = nil; failure = error.localizedDescription }
            }
        }
    }
}

private struct JumpCounter:View {
    @EnvironmentObject private var desk:Desk
    let position:Int
    let count:Int
    let sheets:Bool
    @LocalState private var editing = false
    @LocalState private var value = ""
    @FocusState private var focused:Bool

    private func begin() {
        value = ""
        editing = true
        focused = true
    }

    var body:some View {
        Group {
            if editing {
                TextField(sheets ? "张数" : "页码",text:$value)
                    .multilineTextAlignment(.center).frame(width:65).focused($focused)
                    .onAppear { focused = true }
                    .onSubmit {
                        if desk.jumpTo(value) { editing = false; desk.window?.makeFirstResponder(nil) }
                        else { desk.toast("请输入 1 到 \(count) 之间的数字") }
                    }
                    .onExitCommand { editing = false }
                    .onChange(of:focused) { _,active in if !active { editing = false } }
            } else {
                Button(action:begin) {
                    Text(sheets ? "第 \(position) / \(count) 张" : "\(position) / \(count)")
                        .monospacedDigit().lineLimit(1).frame(minHeight:26).contentShape(Rectangle())
                }.buttonStyle(.plain).help("跳转到… ⌘J")
            }
        }.onChange(of:desk.focusJump) { _,_ in begin() }
    }
}

struct PreviewArea: View {
    @EnvironmentObject var desk: Desk
    let page: Sheet
    let tool: Tool
    @GestureState private var magnification:CGFloat = 1
    private var currentZoom:CGFloat { Desk.limitedZoom(desk.zoom*magnification) }
    private var pinch:some Gesture {
        MagnifyGesture().updating($magnification) { value,state,_ in state = value.magnification }
            .onEnded { desk.zoomBy($0.magnification) }
    }
    static func request(for page: Sheet, tool: Tool, desk: Desk) -> RenderRequest {
        if desk.area != nil { return RenderRequest(pages:[page],pixels:2600) }
        if (tool == .compress || tool == .officeSlim) && !desk.showOriginal, let preview = desk.compressed?.pages[page.id] {
            return RenderRequest(pages:[preview],pixels:2400)
        }
        if tool == .crop { return RenderRequest(pages: [page.fullPage], pixels: 2100) }
        if tool == .find || tool == .edit { return RenderRequest(pages:[page],pixels:2200) }
        if tool == .annotate || tool == .redact { return RenderRequest(pages: [page.basePage], pixels: 2200) }
        let opts = desk.options
        if tool == .resize { return RenderRequest(pages:[page], photo:opts.photo) }
        if tool == .cutout { return RenderRequest(pages:[page], pixels:4096,cutout:desk.maskBrush.original ? nil : opts.cutout) }
        if tool == .scan {
            return RenderRequest(pages: [page], pixels: 1900, scan: desk.adjustingScan ? nil : opts.scan)
        }
        if tool == .mark && opts.mark.usable, let job = try? desk.job(),
           let group = job.groups.first(where: { $0.contains(where: { $0.id == page.id }) }),
           let index = group.firstIndex(where: { $0.id == page.id }) {
            return RenderRequest(pages: [page], pixels: 1800, paper: opts.paper, margin: opts.margin,
                                 mark: opts.mark, position: index+1, total: group.count)
        }
        if tool.composite { return RenderRequest(pages:[]) }
        if !tool.pdfOutput || tool == .searchable { return RenderRequest(pages: [page], pixels: 2200) }
        return RenderRequest(pages: [page], pixels: 2400, paper: opts.paper, margin: opts.margin)
    }
    var body: some View {
        let proof = tool.paged ? (try? desk.job(editingDelivery:true))?.pagedPreview(focus:page.id,position:desk.proofIndex) : nil
        VStack(spacing: 0) {
            if tool == .visual && proof == nil {
                ContentUnavailableView("选择两个版本",systemImage:tool.symbol,
                                       description:Text("拖入另一份文件，或选两页"))
            } else {
            PreviewImage(session: desk.previews, request: proof?.request ?? Self.request(for: page, tool: tool, desk: desk)) { image in
                if tool == .crop || desk.area != nil {
                    GeometryReader { area in
                        let fit = max(0,min((area.size.width-44)/image.size.width,(area.size.height-44)/image.size.height))
                        let clipping = desk.area != nil
                        let region = Binding<CGRect>(get:{ clipping ? (desk.area ?? Sheet.full):page.crop },set:{ box in
                            guard desk.current?.id == page.id, desk.busy == nil else { return }
                            if clipping {
                                if desk.area != nil { desk.area = box }
                            } else if desk.tool == .crop { desk.setCrop(box,for:page.id) }
                        })
                        ScrollView([.horizontal,.vertical]) {
                            CropCanvas(image:image,crop:region,exitArea:clipping ? { desk.clearSelection() } : nil)
                                .frame(width:max(area.size.width-20,fit*image.size.width*currentZoom+24),
                                       height:max(area.size.height-20,fit*image.size.height*currentZoom+24))
                                .padding(10)
                        }.defaultScrollAnchor(.center,for:.sizeChanges).simultaneousGesture(pinch)
                    }
                } else {
                    GeometryReader { geo in
                        let size = image.size
                        let fit = min((geo.size.width - 52) / size.width, (geo.size.height - 52) / size.height)
                        let width = max(1, fit * size.width * currentZoom)
                        let height = max(1, fit * size.height * currentZoom)
                        ScrollView([.horizontal, .vertical]) {
                            Image(nsImage: image).resizable().interpolation(.high).frame(width: width, height: height)
                                .background { if (tool == .resize && desk.options.photo.codec.alpha) || tool == .cutout { Checkerboard() } }
                                .shadow(color: .black.opacity(0.15), radius: 7, y: 3)
                                .overlay {
                                    if tool == .slice { CutLines(options: $desk.options.slice) }
                                    if tool == .scan && desk.adjustingScan { ScanCorners(page: page).id(page.id) }
                                    if tool == .cutout && desk.maskBrush.tool != .view { MaskCanvas(page:page).id(page.id) }
                                    if tool == .annotate || tool == .redact { NoteCanvas(page: page).id(page.id) }
                                    if tool == .find { HitOverlay(page:page).allowsHitTesting(false) }
                                    if tool == .highlights { ExcerptFocus(page:page) }
                                    if tool == .edit { ObjectCanvas(page:page).id(page.id) }
                                    if desk.canSelectText { SelectablePreview(page:page) }
                                }
                                .padding(26).frame(minWidth: geo.size.width, minHeight: geo.size.height)
                        }.defaultScrollAnchor(.center,for:.sizeChanges).simultaneousGesture(pinch)
                    }
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
                .background {
                    if currentZoom == 1, (proof?.total ?? desk.pages.count) > 1 {
                        PreviewScrollArea(desk: desk).allowsHitTesting(false)
                    }
                }
            }
            HStack(spacing: 5) {
                if desk.selectedText != nil {
                    SelectionActions()
                    IconButton("xmark","取消选区 Esc") { desk.clearSelection() }
                } else if let proof {
                    IconButton("chevron.left","上一张") { desk.showProofSide(proof.number - 1) }.disabled(proof.number == 0)
                    JumpCounter(position:proof.number+1,count:proof.total,sheets:true)
                    IconButton("chevron.right","下一张") { desk.showProofSide(proof.number + 1) }.disabled(proof.number + 1 >= proof.total)
                } else if !tool.composite {
                    IconButton("chevron.left", "上一页") { desk.select(desk.index - 1) }.disabled(desk.index == 0)
                    JumpCounter(position:desk.index+1,count:desk.pages.count,sheets:false)
                    IconButton("chevron.right", "下一页") { desk.select(desk.index + 1) }.disabled(desk.index >= desk.pages.count - 1)
                } else { Text("拼接预览").padding(.leading, 6) }
                Spacer()
                if desk.selectedText == nil && desk.supportsArea {
                    Button { desk.toggleArea() } label: {
                        Label(desk.area == nil ? "框选" : "退出框选",systemImage:"rectangle.dashed")
                            .foregroundStyle(desk.area == nil ? Color.ink:Color.linkInk)
                    }.buttonStyle(.plain).help("框选区域，提取文字、表格或图片 ⇧⌘A")
                    Spacer()
                }
                CopyPageImageButton(desk: desk, showShortcut: true)
                IconButton("minus.magnifyingglass", "缩小 ⌘−") { desk.zoomBy(1/1.4) }.disabled(desk.zoom <= 1)
                Button { desk.zoom = 1 } label: {
                    Text(currentZoom == 1 ? "适合窗口" : "\(Int((currentZoom * 100).rounded()))%").monospacedDigit()
                        .frame(minWidth:55)
                }.buttonStyle(.plain).help("适合窗口 ⌘0")
                IconButton("plus.magnifyingglass", "放大 ⌘+") { desk.zoomBy(1.4) }.disabled(desk.zoom >= 12)
            }.font(.system(size: 12)).padding(.horizontal, 14).frame(height: 46)
        }.background(Color.deskBG)
    }
}

struct PageRail: View {
    @EnvironmentObject var desk: Desk
    let page: Sheet
    var body: some View {
        let included = desk.explicitRange
        VStack(spacing: 0) {
            HStack {
                Text(included.isEmpty ? "页面" : "已选 \(included.count) 页").fontWeight(.semibold)
                Spacer()
                IconButton("square.grid.2x2", "页面总览 ⌘2") { desk.overview = true }
                PageMenu(included:included)
            }.padding(.horizontal, 12).frame(height: 48)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 5) {
                        ForEach(Array(desk.pages.enumerated()), id: \.element.id) { i, item in
                            row(i, item, included: included.contains(i)).id(item.id)
                        }
                    }.padding(.horizontal, 9).padding(.bottom, 10)
                }.ordering(.rail,enabled:desk.pages.count>1 && desk.busy==nil) { source,target in
                    if let j=desk.pages.firstIndex(where:{ $0.id==target }) { desk.moveBatch(source,to:j) }
                }.onChange(of: desk.selected, initial:true) { _, id in
                    if let id { proxy.scrollTo(id) }
                }
            }
            Divider()
            HStack(spacing: 6) {
                IconButton("arrow.up", "上移一页") { desk.move(page.id, to: desk.index - 1) }.disabled(desk.index == 0)
                IconButton("arrow.down", "下移一页") { desk.move(page.id, to: desk.index + 1) }.disabled(desk.index >= desk.pages.count - 1)
                IconButton("rotate.left", "向左旋转") { desk.rotate(page.id, steps: 3) }
                IconButton("rotate.right", "向右旋转") { desk.rotate(page.id) }
                IconButton("trash", "移除页面") { desk.delete(page.id) }
            }.frame(height: 46)
        }.background(Color.pale).frame(width: 211)
    }
    private func row(_ i: Int, _ item: Sheet, included: Bool) -> some View {
        let active = item.id == page.id
        let file = desk.original(item)
        let preview = desk.tool == .crop ? item.fullPage : item
        return HStack(spacing: 10) {
            PreviewImage(session: desk.previews, request: RenderRequest(pages: [preview], pixels: 150)) { image in
                Image(nsImage: image).resizable().scaledToFit().shadow(color: .black.opacity(0.16), radius: 2, y: 1)
            }.frame(width: 43, height: 57)
                .overlay(alignment: .topLeading) {
                    if let title = item.chapter {
                        Image(systemName: "bookmark.fill").font(.caption).foregroundStyle(.orange)
                            .shadow(color:.black.opacity(0.17),radius:1).help(title)
                    }
                }
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 5) {
                    Text("第 \(i+1) 页").font(.system(size: 13, weight: .semibold))
                    if item.hasCrop { Image(systemName: "crop").font(.caption) }
                    if !item.notes.isEmpty { Image(systemName: item.covered ? "rectangle.fill" : "pencil").font(.caption) }
                    Spacer(minLength: 0)
                    if included { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.linkInk) }
                    else { Image(systemName: "line.3.horizontal").font(.caption2).foregroundStyle(Color.dim.opacity(0.65)) }
                }.foregroundStyle(active ? Color.linkInk : Color.ink)
                Text(item.sourceLabel(file)).font(.system(size: 11)).lineLimit(1).truncationMode(.middle).foregroundStyle(Color.dim)
            }
        }.padding(10).frame(maxWidth: .infinity)
            .background(active ? Color.linkInk.opacity(0.105) : .clear, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.linkInk.opacity(active ? 0.45 : 0), lineWidth: 1.2))
            .contentShape(Rectangle()).onTapGesture { desk.clickPage(i, modifiers: NSEvent.modifierFlags) }
            .help("\(item.sourceDescription(file))\n拖动排序，按住 ⌘ 点选或 ⇧ 连选")
            .orderItem(item.id)
            .contextMenu {
                Button("复制此页") { desk.duplicate(item.id) }
                Button("编辑书签") { desk.select(i); desk.changeTool(.outline) }
                Button("在后面插入空白页") { desk.insertBlank(after: item.id) }
                Button("移到最前") { desk.move(item.id, to: 0) }
                Button("移到最后") { desk.move(item.id, to: desk.pages.count - 1) }
                Button("向右旋转") { desk.rotate(item.id) }
                Button("仅导出此页") { desk.select(i); desk.options.range = String(i+1) }
                Button("移除此页") { desk.delete(item.id) }
                Divider()
                Button("整份文件前移") { desk.moveSource(item.id, by: -1) }
                Button("整份文件后移") { desk.moveSource(item.id, by: 1) }
                Button("移除整份文件") { desk.delete(item.id, wholeFile: true) }
                Button("在访达中显示原件") { NSWorkspace.shared.activateFileViewerSelecting([file]) }
            }
    }
}

struct CutLines: View {
    @Binding var options: SliceOptions
    var body: some View {
        GeometryReader { geo in
            ZStack {
                ForEach(Array(options.frames.enumerated()), id: \.offset) { i, part in
                    Text("\(i+1)").font(.caption.weight(.medium)).foregroundStyle(.white).padding(4)
                        .background(Color.brand.opacity(0.85), in: Circle())
                        .position(x: part.midX * geo.size.width, y: part.midY * geo.size.height)
                }
                ForEach(1..<options.columns, id: \.self) { i in
                    line(vertical: true, length: geo.size.height)
                        .position(x: options.xCuts[i] * geo.size.width, y: geo.size.height / 2)
                        .gesture(DragGesture(coordinateSpace: .named("cutArea")).onChanged { value in
                            if options.columns == 2 {
                                options.cutX = max(0.05, min(0.95, value.location.x / max(geo.size.width, 1)))
                            }
                        })
                }
                ForEach(1..<options.rows, id: \.self) { i in
                    line(vertical: false, length: geo.size.width)
                        .position(x: geo.size.width / 2, y: options.yCuts[i] * geo.size.height)
                        .gesture(DragGesture(coordinateSpace: .named("cutArea")).onChanged { value in
                            if options.rows == 2 {
                                options.cutY = max(0.05, min(0.95, value.location.y / max(geo.size.height, 1)))
                            }
                        })
                }
            }.coordinateSpace(name: "cutArea")
        }
    }
    private func line(vertical: Bool, length: CGFloat) -> some View {
        Rectangle().fill(Color.brand)
            .frame(width: vertical ? 2 : length, height: vertical ? length : 2)
            .shadow(color: .white, radius: 1)
            .frame(width: vertical ? 14 : length, height: vertical ? length : 14)
            .contentShape(Rectangle())
    }
}
