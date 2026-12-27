import AppKit
import PDFKit

enum ContentWorkflowTests {
    @MainActor static func run() async throws {
        let f = try TestFiles()
        defer { f.clean() }
        let single = f("单页.pdf")
        try ContentEditingTests.sample(single)
        let source = f("计划.pdf")
        let input = try PDFEngine.load(single)
        try LocalPDF.assemble([input[0],input[0].duplicate()],to:source)
        let before = try Data(contentsOf:source)
        let desk = Desk()
        defer { desk.cleanup() }
        desk.receive([source],as:.edit)
        try await BatchTests.wait(desk)
        try expect(desk.tool == .edit && !desk.home && desk.result == nil,"拖入编辑工具不自动另存")
        let first = desk.pages[0].id
        await desk.inspectContent(desk.pages[0])
        guard let layer = desk.content?.layer, let item = layer.items.first(where:{$0.text == "材料清单"}) else {
            throw DeskError(desk.content?.problem ?? "缺少原页对象")
        }
        desk.select(1)
        desk.changeContent(.remove,item:item,layer:layer)
        try expect(desk.busy == nil && desk.history.isEmpty,"不得把上一页的选择应用到下一页")
        desk.select(0)
        await desk.inspectContent(desk.pages[0])
        let prepared = desk.content!.layer!
        desk.changeContent(.text("申请明细",.blue),item:item,layer:prepared)
        try await BatchTests.wait(desk)
        let edited = desk.pages[0]
        try expect(edited.sourceLabel(source) == "计划.pdf" && edited.originalIndex == 0,"编辑后缩略图不应展示空白页")
        try expect(edited.id != first && edited.parentSource == source && desk.original(edited) == source &&
                   desk.sourceCount == 1 && desk.current?.id == edited.id && !desk.history.isEmpty,"保留原文件归属和选择")
        var job = try desk.job()
        try expect(job.name(job.pages,number:0) == "计划-编辑.pdf","不使用内部临时名称")
        let copy = try job.execute(to:f("result.pdf")){ _,_ in }
        let doc = PDFDocument(url:copy)!
        try expect(doc.pageCount == 2 && doc.page(at:0)?.string?.contains("申请明细") == true &&
                   doc.page(at:1)?.string?.contains("材料清单") == true,"只改指定页")
        try reject("不得用编辑结果覆盖源文件") { _ = try job.execute(to:source,replace:true) { _,_ in } }
        desk.undo()
        try expect(desk.current?.id == first && desk.pages[0].source == source,"撤销当前页面编辑")
        desk.redo()
        try expect(desk.current?.id == edited.id,"重做当前页面编辑")
        desk.changeTool(.text)
        job = try desk.job()
        let text = try job.execute(to:f("text.txt")){ _,_ in }
        try expect(try String(contentsOf:text,encoding:.utf8).contains("申请明细"),"提取正文应读到新文字")
        try expect(try Data(contentsOf:source) == before,"保留原始文档")
        desk.changeTool(.edit)
        desk.select(1)
        await desk.inspectContent(desk.pages[1])
        let second = desk.content!.layer!
        let target = second.items.first(where:{$0.text == "Project 2026"})!
        desk.changeContent(.remove,item:target,layer:second)
        try await BatchTests.wait(desk)
        try expect(desk.pages[1].originalIndex == 1 && desk.pages[1].sourceLabel(source) == "计划.pdf",
                   "编辑后保持原件页码")
        desk.insertBlank(after:desk.pages[1].id)
        try expect(desk.pages[2].sourceLabel(source) == "空白页","插入的空白页仍有独立标记")
        desk.reset()
        try expect(try FileStamp(edited.source) == nil && desk.content == nil,"返回首页后清理临时页面")
        print("OK  select and edit one repeated page, grouping, export, source protection, undo, redo and cleanup")
    }
}
