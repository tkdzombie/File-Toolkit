import AppKit

enum GalleryTests {
    @MainActor static func run() async throws {
        let f=try TestFiles()
        defer { f.clean() }
        let pdf=f("图.pdf"),doc=f("图文.docx"),book=f("图表.xlsx")
        let art=try OfficeSlimTests.artwork()
        try ImageResourceTests.make(pdf)
        try OfficeSlimTests.fixture(doc,jpg:art.jpg,png:art.png)
        try OfficeSlimTests.workbook(book,jpg:art.jpg)
        let desk=Desk()
        defer { desk.reset() }
        try expect(Tool.search("PPT提取图片").first == .extract && Tool.search("Word提取原图").first == .extract &&
                   Set(Tool.extract.inputTypes)==Set(["pdf","docx","xlsx","pptx"]),"从原工具搜索图片提取，不另设入口")
        desk.load([doc,pdf],as:.extract,direct:true)
        try await BatchTests.wait(desk)
        try expect(desk.error==nil && !desk.home && desk.tool == .extract && desk.result==nil &&
                   desk.pages.map(\.source)==[doc,pdf,pdf],"拖入 Office 和 PDF 直接读原件，无需先调用转换器")
        try reject("未看到图片不可误触 ⌘S") { _=try desk.job() }
        await desk.prepareMedia()
        guard let original=desk.media else { throw DeskError(desk.mediaIssue ?? "没有媒体库") }
        try expect(original.included.count==4,"图片预览默认全部可见")
        desk.setMediaChoice(.none)
        try reject("未勾选不可保存") { _=try desk.job() }
        desk.setMediaChoice(.invert)
        desk.toggleMedia(0)
        desk.media?.minEdge=800
        try expect(try desk.job().media?.included.map(\.id)==[1],"反选并保留当前尺寸")
        desk.load([book])
        try await BatchTests.wait(desk)
        try expect(desk.media==nil && desk.pages.count==4,"追加文件使导出不可误用旧预览")
        await desk.prepareMedia()
        try expect(desk.media?.included.map(\.id)==[1,4],"追加文件保留之前的勾选和筛选条件")
        desk.media?.source=book
        try await desk.run(desk.job(),to:f.root,replace:false)
        desk.busy=nil
        guard let file=desk.receipt?.files.first else { throw DeskError("没有后续图片处理入口") }
        try expect(try desk.receipt?.files.count==1 && Data(contentsOf:file)==art.jpg,"只导出筛选文件的图片")
        desk.media?.source=nil
        try expect(desk.result==nil,"改变筛选后旧结果不冒充新选择")
        desk.changeTool(.organize)
        try await BatchTests.wait(desk)
        try expect(desk.error==nil && desk.tool == .organize && desk.pages.allSatisfy(\.isPDF) && desk.media==nil &&
                   desk.pages.filter({ $0.source==pdf }).count==2,"离开图库自动生成可操作的页面")
        desk.undo()
        try expect(!desk.pages.isEmpty && desk.pages.allSatisfy(\.isPDF) && !desk.pages.map(desk.original).contains(book),"撤销不还原未渲染的 Office 占位")
        desk.redo()
        try expect(desk.pages.allSatisfy(\.isPDF) && desk.pages.map(desk.original).contains(book),"重做也只显示真页面")
        desk.reset()
        desk.load([pdf],as:.extract)
        try await BatchTests.wait(desk)
        desk.options.range="2"
        await desk.prepareMedia()
        try expect(desk.media?.included.compactMap(\.page)==[2],"按页筛选")
        desk.options.range="9"
        try expect(desk.media==nil,"无效页码即时撤销旧预览")
        await desk.prepareMedia()
        try expect(desk.media==nil && desk.mediaIssue != nil,"页码超界提示")
        desk.options.range=""
        let pending=Task { await desk.prepareMedia() }
        await Task.yield()
        desk.changeTool(.crop)
        await pending.value
        try expect(desk.tool == .crop && desk.media==nil && desk.mediaIssue==nil,"切换工具忽略已过期的异步预览")
        desk.reset()
        desk.load([doc],as:.extract)
        try await BatchTests.wait(desk)
        try Data("changed".utf8).write(to:doc)
        desk.changeTool(.word)
        try await BatchTests.wait(desk)
        try expect(desk.tool == .extract && desk.error != nil,"过期原件拒绝切换，保留现场")
        print("OK  gallery readiness, selection and filters, append, page range, stale results and lazy layout")
    }
}
