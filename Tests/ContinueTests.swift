import AppKit
import PDFKit

enum ContinueTests {
    @MainActor static func run() async throws {
        let f = try TestFiles()
        defer { f.clean() }
        let a = try f.pdf("Z - 中国.pdf",pages:2)
        let b = try f.pdf("A.pdf",pages:1)
        let desk = Desk()
        defer { desk.cleanup() }
        desk.receive([a,b])
        try await BatchTests.wait(desk)
        guard let old = desk.result else { throw DeskError(desk.error ?? "没有合并结果") }
        let state = desk.pages.map(\.id)
        desk.receive([f("Missing.pdf")])
        try await BatchTests.wait(desk)
        try expect(desk.error != nil && desk.result == old && desk.quickResult && desk.pages.map(\.id) == state,"失败时保留上一步下载和编辑入口")
        desk.error = nil
        desk.receive([a],as:.raster)
        desk.cancelAll()
        try await BatchTests.wait(desk)
        try expect(desk.quickResult && desk.result == old,"停止时保留上一步")
        try expect(desk.followups.contains(.compress) && desk.followups.contains(.edit) && !desk.followups.contains(.photo),"推荐下一步处理")
        desk.continueWith(.mark)
        try await BatchTests.wait(desk)
        try expect(!desk.home && desk.tool == .mark && desk.pages.count == 3 && desk.sourceCount == 1 && desk.original(desk.pages[0]) == old,"合并后直接打开水印预览")
        desk.options.mark.numbered = true
        desk.quickSave()
        try await BatchTests.wait(desk)
        let mark = desk.result
        desk.continueWith(.compress)
        try await BatchTests.wait(desk)
        try expect(desk.tool == .compress && desk.quickResult && desk.recent.count == 3 && desk.pages.first?.source == mark,"编辑导出后续接快速处理")
        desk.continueWith(.protect)
        try await BatchTests.wait(desk)
        try expect(desk.tool == .protect && desk.options.password.isEmpty && !desk.options.mark.numbered && !desk.quickResult,"新步骤清空选项")
        desk.options.password = "示例密码"; desk.options.confirmation = desk.options.password
        desk.quickSave()
        try await BatchTests.wait(desk)
        try expect(desk.result != nil && desk.followups.isEmpty && desk.options.password.isEmpty,"不继续使用受密码保护的输出")
        desk.reset()
        desk.load([a,b],as:.organize)
        try await BatchTests.wait(desk)
        desk.options.grouping = .perSource
        desk.quickSave()
        try await BatchTests.wait(desk)
        guard let folder = desk.result, folder.hasDirectoryPath else { throw DeskError("没有输出目录") }
        _ = try f.pdf(folder.lastPathComponent + "/0 插入的第三份.pdf",pages:3)
        desk.continueWith(.crop)
        try await BatchTests.wait(desk)
        try expect(desk.pages.count==3 && desk.pages[0].source.lastPathComponent.hasPrefix("Z") && desk.pages[2].source.lastPathComponent.hasPrefix("A"),"续接按原顺序，只选择上一步产物。")
        try expect(desk.directory.standardizedFileURL == f.root.standardizedFileURL, "不要在上一批结果中嵌套保存")
        desk.quickSave()
        try await BatchTests.wait(desk)
        let last = desk.result!
        try FileManager.default.removeItem(at:last)
        try Data("altered".utf8).write(to:last)
        desk.continueWith(.compress)
        try await BatchTests.wait(desk)
        try expect(desk.error != nil && desk.tool == .crop && desk.result == last, "检测结果被替换")
        let annotated=try f.pdf("材料-签注.pdf")
        let oldBytes=try Data(contentsOf:annotated)
        var revised=ExportJob(pages:[Sheet(source:annotated)],tool:.annotate,options:.init(),originals:[:])
        let second=try revised.automaticDestination(in:f.root)
        try expect(second.lastPathComponent=="材料-签注 (2).pdf","同类输出避免重复添加后缀 \(second.lastPathComponent)")
        _=try revised.execute(to:second){ _,_ in }
        revised=ExportJob(pages:[Sheet(source:second)],tool:.annotate,options:.init(),originals:[:])
        try expect(try revised.automaticDestination(in:f.root).lastPathComponent=="材料-签注 (3).pdf" &&
                   Data(contentsOf:annotated)==oldBytes,"连续签注递增编号且不覆盖之前的文件")
        let adjusted=ExportJob(pages:revised.pages,tool:.edit,options:.init(),originals:[:])
        try expect(adjusted.name(adjusted.pages,number:0)=="材料-签注 (2)-编辑.pdf","不同工具应保留来源名称")
        let actions=ExportReceipt(output:second,names:[],tool:.annotate)?.suggestions ?? []
        try expect(actions.contains(.highlights),"签注后可直接继续提取重点")
        print("OK  auto & manual continuation, privacy options, stable batch order, changed results, rollback on failure/cancel")
    }
}
