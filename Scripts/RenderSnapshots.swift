import AppKit
import SwiftUI

// Render only our own synthetic views in unshown hosting windows. This is
// independent of the active application, system appearance and clipboard.
@main struct RenderSnapshots {
    @MainActor static func main() async throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        if let icon = NSImage(contentsOfFile:"Resources/AppIcon.icns") { app.applicationIconImage = icon }
        guard CommandLine.arguments.count == 3 else { throw DeskError("请使用 Scripts/test-layout.sh。") }
        let folder = URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
        let samples = URL(fileURLWithPath:CommandLine.arguments[2],isDirectory:true)
        let preferences = "FileToolkit.layout." + UUID().uuidString
        let store = UserDefaults(suiteName:preferences)!
        defer { store.removePersistentDomain(forName:preferences) }
        let desk = Desk(presetStore:store)
        defer { desk.cleanup() }
        let doc = samples.appendingPathComponent("材料.pdf")
        var shots = Set<String>()
        func capture<V:View>(_ v:V,_ name:String,dark:Bool = false,w:CGFloat=885,h:CGFloat=575) async throws {
            let rect = NSRect(x:0,y:0,width:w,height:h)
            let view = NSHostingView(rootView:v
                .frame(width:w,height:h)
                .environmentObject(desk)
                .environment(\.colorScheme,dark ? .dark:.light)
                .background(Color.paperBG).foregroundStyle(Color.ink).tint(Color.linkInk))
            let window = NSWindow(contentRect:rect,styleMask:.borderless,backing:.buffered,defer:false)
            window.isReleasedWhenClosed = false
            window.contentView = view
            window.appearance = NSAppearance(named:dark ? .darkAqua:.aqua)
            defer { window.contentView = nil; window.close() }
            view.frame = rect
            view.layoutSubtreeIfNeeded()
            // Give asynchronous thumbnail and preview renderers time to attach.
            try await Task.sleep(for:.milliseconds(480))
            view.layoutSubtreeIfNeeded()
            guard !window.isVisible, view.frame.size == rect.size,
                  let bitmap = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:Int(w),pixelsHigh:Int(h),
                        bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,
                        bytesPerRow:0,bitsPerPixel:0) else { throw DeskError("离屏画布无效") }
            bitmap.size = rect.size
            view.cacheDisplay(in:rect,to:bitmap)
            guard let image = bitmap.representation(using:.png,properties:[:]), image.count > 6000,
                  shots.insert(name).inserted else { throw DeskError("视图空白或重复 \(name)") }
            try image.write(to:folder.appendingPathComponent(name+".png"),options:.withoutOverwriting)
        }
        func load(_ tool:Tool,files:[URL]) async throws -> Sheet {
            desk.reset()
            desk.load(files,as:tool)
            let end = Date().addingTimeInterval(75)
            while desk.busy != nil && Date()<end { try await Task.sleep(for:.milliseconds(20)) }
            guard let page = desk.current, desk.busy == nil, desk.tool == tool, desk.error == nil else {
                throw DeskError(desk.error ?? "缺少样本 \(tool.title)")
            }
            return page
        }
        for night in [false, true] {
            let wheel = WheelDropView(desk: desk, dismiss: {})
            let window = NSWindow(contentRect: wheel.bounds, styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = wheel
            window.appearance = NSAppearance(named: night ? .darkAqua : .aqua)
            wheel.configure(night ? [doc, samples.appendingPathComponent("chapters.pdf")] : [doc],
                            at: CGPoint(x: 164, y: 164))
            wheel.updateSelection(night ? CGPoint(x: 164, y: 272) : CGPoint(x: 274, y: 164))
            guard let bitmap = wheel.bitmapImageRepForCachingDisplay(in: wheel.bounds) else { throw DeskError("快捷盘画布无效") }
            wheel.cacheDisplay(in: wheel.bounds, to: bitmap)
            guard let png = bitmap.representation(using: .png, properties: [:]), png.count > 6000 else { throw DeskError("快捷盘为空") }
            try png.write(to: folder.appendingPathComponent(night ? "wheel-dark.png" : "wheel.png"))
            window.close()
        }
        guard desk.receiveWheel([doc], tool: .text), let preview = desk.wheelPreview else {
            throw DeskError("无法加载菜单栏识别样本")
        }
        let end = Date().addingTimeInterval(30)
        while preview.work.busy != nil && Date() < end { try await Task.sleep(for: .milliseconds(25)) }
        guard preview.canConfirm else { throw DeskError(preview.work.error ?? "菜单栏识别样本无法导出") }
        let card = WheelCard(owner: desk, work: preview.work, preview: preview, close: {}, edit: {}, chooseFolder: {}, saveAs: {})
        let size = WheelCard.size
        try await capture(card, "wheel-text", w: size.width, h: size.height)
        try await capture(card, "wheel-text-dark", dark: true, w: size.width, h: size.height)
        preview.selectDestination(folder.path)
        desk.confirmWheel(preview)
        while preview.work.busy != nil && Date() < end { try await Task.sleep(for: .milliseconds(25)) }
        guard let result = preview.work.result, result.pathExtension == "txt" else {
            throw DeskError(preview.work.error ?? "快捷盘识别输出失败")
        }
        try await capture(card, "wheel-saved", w: size.width, h: size.height)
        desk.discardWheel(preview)
        guard desk.receiveWheel([doc], tool: .raster), let next = desk.wheelPreview else {
            throw DeskError("无法加载菜单栏转图样本")
        }
        let ready = Date().addingTimeInterval(30)
        while next.work.busy != nil && Date() < ready { try await Task.sleep(for: .milliseconds(25)) }
        if next.work.options.format != .png { next.selectAction(WheelAction(tool: .raster, format: .png)) }
        next.work.turnPreview(by: 1)
        next.selectDestination(URL.downloadsDirectory.path)
        guard next.canConfirm, next.page?.number == 1, desk.recentFolders.first?.path == folder.path else {
            throw DeskError("未保留上次导出位置或转图页码")
        }
        let raster = WheelCard(owner: desk, work: next.work, preview: next, close: {}, edit: {}, chooseFolder: {}, saveAs: {})
        try await capture(raster, "wheel-raster", w: size.width, h: size.height)
        try await capture(raster, "wheel-raster-dark", dark: true, w: size.width, h: size.height)
        desk.discardWheel(next)
        let files = [doc, samples.appendingPathComponent("chapters.pdf")]
        guard desk.receiveWheel(files, tool: .organize), let batch = desk.wheelPreview else {
            throw DeskError("无法加载批量预览")
        }
        let batchReady = Date().addingTimeInterval(30)
        while batch.work.busy != nil && Date() < batchReady { try await Task.sleep(for: .milliseconds(25)) }
        guard batch.selectGrouping(.perSource) else { throw DeskError("无法切换为按文件导出") }
        let group = WheelCard(owner: desk, work: batch.work, preview: batch, close: {}, edit: {}, chooseFolder: {}, saveAs: {})
        try await capture(group, "wheel-group", w: size.width, h: size.height)
        desk.discardWheel(batch)
        desk.clearRecent()
        let issue = ImportRecovery(files: ["立项申请.pdf", "采购清单.pdf", "报价单.pdf"].map { samples.appendingPathComponent($0) },
                                   mode: .organize, direct: true, sizing: nil, format: nil,
                                   message: "无法读取「采购清单.pdf」，请确认 PDF 完整且可访问。")
        try await capture(ImportRecoveryPanel(request: issue), "retry", w: 488, h: 302)
        try await capture(Guide(),"guide",w:540,h:528)
        let sections=try await load(.outline,files:[samples.appendingPathComponent("chapters.pdf")])
        guard let first=sections.bookmarks.first,let item=desk.addBookmark("设备与材料",on:0,after:first.id) else {
            throw DeskError("无法添加书签")
        }
        desk.adjustBookmark(item,.indent)
        try await capture(Editor(tool:.outline,page:desk.pages[0]),"tree-editor")
        desk.changeTool(.split)
        desk.options.splitMode = .bookmarks
        desk.options.bookmarkDepth=2
        try await capture(Editor(tool:.split,page:desk.pages[0]),"tree-split",dark:true)
        let tables=try await load(.sheetRows,files:["三月.csv","四月.tsv"].map { samples.appendingPathComponent("rows/"+$0) })
        for mode in [RowOptions.Mode.match,.split,.compare] {
            desk.changeRows { $0.options.mode=mode }
            await desk.prepareRows()
            guard desk.rowWork?.ready==true else { throw DeskError("表格操作无法预览") }
            try await capture(Editor(tool:.sheetRows,page:tables),"table-"+mode.rawValue,dark:mode == .compare)
        }
        desk.appendRowCriterion()
        desk.changeRows { $0.options.compact=true }
        await desk.prepareRows()
        guard desk.rowWork?.plan.options.criteria.count==1,desk.rowWork?.ready==true else { throw DeskError("逐项核对无法预览") }
        try await capture(Editor(tool:.sheetRows,page:tables),"table-逐项")
        let calc=try await load(.sheetRows,files:[samples.appendingPathComponent("rows/公式.xlsx")])
        try await capture(Editor(tool:.sheetRows,page:calc),"table-calculate")
        desk.changeRows { $0.picks[0].range="A2:F3" }
        await desk.prepareRows()
        try await capture(Editor(tool:.sheetRows,page:calc),"table-confirm",dark:true)
        let joined=try await load(.officeAssembly,files:["A","B"].map { samples.appendingPathComponent("word-assembly/"+$0+".docx") })
        await desk.prepareAssembly()
        try await capture(Editor(tool:.officeAssembly,page:joined),"assembly-merge")
        try await capture(Editor(tool:.officeAssembly,page:joined),"assembly-merge-night",dark:true,w:1020,h:674)
        let word=try await load(.officeAssembly,files:[samples.appendingPathComponent("word-assembly/combined.docx")])
        await desk.prepareAssembly()
        desk.toggleAssembly(0)
        try await capture(Editor(tool:.officeAssembly,page:word),"assembly-chapters")
        desk.options.assembly.word = .breaks
        await desk.prepareAssembly()
        try await capture(Editor(tool:.officeAssembly,page:word),"assembly-missing",dark:true)
        let slides=try await load(.officeAssembly,files:[samples.appendingPathComponent("slide-assembly/combined.pptx")])
        desk.options.assembly.custom=true
        desk.options.assembly.ranges="４＋１，２－３"
        await desk.prepareAssembly()
        guard desk.assemblyInfo?.parts.count==2 else { throw DeskError("不连续范围失效") }
        try await capture(Editor(tool:.officeAssembly,page:slides),"assembly-slides")
        desk.options.assembly.ranges="3,1-4"
        await desk.prepareAssembly()
        guard desk.assemblyIssue?.contains("第 3 页")==true else { throw DeskError("未识别冲突页") }
        try await capture(Editor(tool:.officeAssembly,page:slides),"assembly-conflict",dark:true)
        let p = try await load(.organize,files:[doc])
        guard let map = try PageText(p) else { throw DeskError("文字") }
        desk.selection = map.word(at:.init(x:0.107,y:0.055))
        try await capture(Editor(tool:.organize,page:p),"selection")
        desk.commentSelection()
        guard let comment=desk.commentDraft else { throw DeskError("缺少选区") }
        try await capture(CommentEditor(draft:comment),"comment",w:414,h:372)
        var changed=comment.item
        changed.kind = .wave
        changed.color = .red
        changed.comment = "请再核对一下单价和数量，补齐后发给采购。"
        let modified=CommentDraft(page:p,item:changed,quote:"材料清单")
        try await capture(CommentEditor(draft:modified),"comment-night",dark:true,w:414,h:372)
        desk.commentDraft=nil
        desk.openDelivery()
        guard let cleanDraft = desk.deliveryDraft else { throw DeskError("缺少 PDF 导出设置") }
        try await capture(DeliveryEditor(draft:cleanDraft),"delivery",w:722,h:478)
        desk.deliveryDraft = nil
        desk.options.delivery = PDFDelivery(style:PDFStyle(quality:.standard,imageOnly:true,clearProperties:true),
                                            marked:true,secure:true)
        desk.options.mark.text = "示例水印"
        desk.options.mark.numbered = true
        desk.openDelivery(enabling:.protect)
        guard let secret = desk.deliveryDraft else { throw DeskError("缺少密码选项") }
        try await capture(DeliveryEditor(draft:secret),"delivery-password",dark:true,w:722,h:478)
        desk.deliveryDraft = nil
        desk.options.password = "Example-only"
        desk.options.confirmation = desk.options.password
        desk.openDelivery(enabling:.mark)
        guard let mark = desk.deliveryDraft else { throw DeskError("缺少水印设置") }
        try await capture(DeliveryEditor(draft:mark),"delivery-mark",w:722,h:478)
        desk.deliveryDraft = nil
        try await capture(Editor(tool:.organize,page:p),"delivery-active")
        desk.options = ExportOptions()
        desk.toggleArea()
        desk.area = CGRect(x:0.041,y:0.22,width:0.92,height:0.41)
        try await capture(Editor(tool:.organize,page:p),"area")
        try await capture(Editor(tool:.organize,page:p),"area-night",dark:true)
        let clip = try desk.areaPage()
        let proof = Proof(page:clip,recognized:"材料名称\t数量\t单位\n文件夹\t102\t个\n牛皮纸袋\t105\t只\n标签纸\t108\t张\n资料盒\t111\t个",tablesOnly:true,spreadsheet:true,area:desk.area)
        try await capture(ProofEditor(proof:proof),"grid",w:785,h:512)
        desk.changeTool(.split)
        desk.options.splitMode = .bytes
        try await capture(Editor(tool:.split,page:p),"size-limit",dark:true)
        desk.sizePages()
        desk.options.layout.paper = .legal
        try await capture(Editor(tool:.layout,page:p),"legal")
        desk.options.layout.customMM = CGSize(width:135.2,height:93)
        try await capture(Editor(tool:.layout,page:p),"paper",dark:true)
        desk.options.layout.customMM = CGSize(width:0,height:27)
        try await capture(Editor(tool:.layout,page:p),"bad-paper")
        let reviewed=try await load(.highlights,files:["reader.pdf","review.pdf"].map { samples.appendingPathComponent($0) })
        let entries=try ReviewIndex(desk.pages)
        desk.reviewIndex=entries
        let notes=entries.matching(.all)
        guard notes.count==18,let sticky=notes.first(where:{ $0.entry.title=="便笺" }) else { throw DeskError("缺少批注索引") }
        desk.focusReview(sticky)
        try await capture(Editor(tool:.highlights,page:reviewed),"review-screen")
        try await capture(ReviewList(catalog:entries,filter:.all),"review-list",w:314,h:332)
        desk.editImported(sticky.entry)
        guard let imported=desk.importedDraft else { throw DeskError("批注编辑窗口未打开") }
        try await capture(ImportedCommentEditor(draft:imported),"review-edit",dark:true,w:414,h:318)
        desk.importedDraft=nil
        let full=try await load(.officeSlim,files:["slim.docx","slim.xlsx","slim.pptx"].map { samples.appendingPathComponent($0) })
        desk.previewSize()
        let deadline=Date().addingTimeInterval(75)
        while desk.busy != nil && Date()<deadline { try await Task.sleep(for:.milliseconds(35)) }
        guard desk.compressed != nil,desk.error==nil else { throw DeskError(desk.error ?? "文档瘦身预览失败") }
        try await capture(Editor(tool:.officeSlim,page:full),"office-preview")
        desk.options.slim.limitKB=5000
        try await capture(Editor(tool:.officeSlim,page:full),"office-budget",dark:true)
        let blank=try await load(.extract,files:[doc])
        desk.options.range="9453"
        await desk.prepareMedia()
        try await capture(Editor(tool:.extract,page:blank),"gallery-range-error")
        let prose = try await load(.organize,files:[samples.appendingPathComponent("paragraph.pdf")])
        let para = try PageText(prose)
        guard let span = para?.drag(from:.init(x:0.11,y:0.19),to:.init(x:0.666,y:0.294)) else {
            throw DeskError("段落选取失败")
        }
        desk.selection = span
        try await capture(Editor(tool:.organize,page:prose),"prose")
        let draft = try PageSearch.draft(for:span,on:prose)
        guard let region = draft.paragraph else { throw DeskError("没有段落") }
        desk.editText = draft
        try await capture(ParagraphEditor(draft:draft,region:region),"paragraph",w:622,h:485)
        try await capture(ParagraphEditor(draft:draft,region:region),"paragraph-dark",dark:true,w:622,h:485)
        let art = try await load(.edit,files:[samples.appendingPathComponent("art.pdf")])
        await desk.inspectContent(art)
        guard let content = desk.content?.layer, let target = content.items.first(where:{ $0.image != nil }) else {
            throw DeskError("插图编辑器未找到图片")
        }
        desk.content?.selected = target.id
        try await capture(Editor(tool:.edit,page:art),"art-selected")
        let photo = try PictureDraft.read(target,layer:content)
        desk.editPicture = photo
        try await capture(IllustrationEditor(draft:photo),"art-dialog",w:610,h:490)
        let changes = PictureEdit(crop:CGRect(x:0,y:0,width:1,height:0.5),flipX:true,opacity:0.6)
        desk.editPicture?.edit = changes
        try await capture(IllustrationEditor(draft:photo),"art-changed",dark:true,w:610,h:490)
        desk.reset()
        for kind in ToolGroup.allCases {
            desk.group = kind
            try await capture(Home(),"home-"+kind.rawValue)
            try await capture(Home(),"night-"+kind.rawValue,dark:true,w:1020,h:674)
        }
        for tool in Tool.allCases {
            let files:[String]
            switch tool {
            case .officeFormat,.word: files = ["native.docx"]
            case .officeSlim: files = ["slim.docx"]
            case .officeAssembly: files = ["book-assembly/joined.xlsx"]
            case .sheetRows: files = ["rows/三月.csv","rows/四月.tsv"]
            case .extract: files = ["slim.docx","slim.xlsx","slim.pptx","placed.pdf"]
            case .visual,.compare: files = ["材料.pdf","native-batch.pdf"]
            case .form: files = ["filled.pdf"]
            case .highlights: files = ["review.pdf"]
            case .scan: files = ["scan-test.png"]
            case .cutout,.resize,.cards: files = ["object.png"]
            case .xlsx,.csv: files = ["grid.png"]
            case .photo: files = ["grid.png","scroll.png"]
            default: files = ["材料.pdf"]
            }
            let page = try await load(tool,files:files.map { samples.appendingPathComponent($0) })
            if tool == .officeAssembly {
                await desk.prepareAssembly()
                guard desk.assemblyInfo?.valueCount==2 else { throw DeskError("跨表检查失效") }
                try await capture(Editor(tool:tool,page:page),"assembly-references")
                desk.options.assembly.freeze=true
                guard desk.assemblyInfo?.parts.count==4 else { throw DeskError("拆合预览失效") }
                desk.toggleAssembly(2)
            }
            if tool == .extract {
                await desk.prepareMedia()
                guard let first=desk.media?.included.first else { throw DeskError("没有图片预览") }
                desk.toggleMedia(1)
                try await capture(MediaDetail(picture:first),"gallery-preview",dark:true,w:774,h:524)
            }
            if tool == .mark { desk.options.mark.text = "样本" }
            try await capture(Editor(tool:tool,page:page),"light-"+tool.rawValue)
            try await capture(Editor(tool:tool,page:page),"dark-"+tool.rawValue,dark:true,w:1020,h:674)
        }
        print("PASS  \(shots.count) offscreen view renders for \(Tool.allCases.count) tools, selection, table proof and home tabs")
    }
}
