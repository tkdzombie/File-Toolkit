import AppKit
import UniformTypeIdentifiers

enum TransferTests {
    @MainActor static func run() async throws {
        let frame = CGRect(x:10,y:20,width:1000,height:640)
        for point in [CGPoint(x:15,y:25),CGPoint(x:580,y:504),CGPoint(x:1004,y:654)] {
            try expect(!ResultDragSource.atEdge(position:point,in:frame),"窗内松手应延续工具操作")
        }
        for point in [CGPoint(x:13,y:80),CGPoint(x:500,y:21),CGPoint(x:1009,y:300),CGPoint(x:540,y:710)] {
            try expect(ResultDragSource.atEdge(position:point,in:frame),"拖到窗口四边交给系统")
        }
        let f = try TestFiles()
        defer {f.clean()}
        let z = try f.pdf("原文 Z.pdf",pages:2)
        let a = try f.pdf("Other.pdf")
        let desk = Desk()
        defer {desk.cleanup()}
        let board = NSPasteboard.withUniqueName()
        defer {board.releaseGlobally()}
        func reference() -> URL? {
            (board.readObjects(forClasses:[NSURL.self],options:[.urlReadingFileURLsOnly:true]) as? [URL])?.first
        }
        board.setString("其他内容",forType:.string)
        desk.copyResult(to:board)
        try expect(board.string(forType:.string) == "其他内容","空白状态不动剪贴板")
        desk.receive([z,a])
        try await BatchTests.wait(desk)
        guard let file = desk.result else {throw DeskError("缺少导出文件")}
        desk.copyResult(to:board)
        try await BatchTests.wait(desk)
        try expect(reference()?.standardizedFileURL == file.standardizedFileURL,"可以复制并粘贴结果文件")
        let item = desk.resultProvider(file)
        let delivered = try await FinderDrop.urls([item])
        try expect(delivered == [file],"拖给其他应用时必须是文件 URL")
        try expect(desk.isResultDrop([item]) && !desk.isResultDrop([item,item]),"区分站内继续和普通文件")
        try expect(!desk.isResultDrop([NSItemProvider(object:file as NSURL)]),"访达中重新拖入的成品应当按新文件处理")
        desk.receive([z],as:.raster)
        try await BatchTests.wait(desk)
        guard let folder = desk.result, folder.hasDirectoryPath else {throw DeskError("应生成结果文件夹")}
        try expect(!desk.isResultDrop([item]),"之前的拖放不可指向新结果")
        let initial = board.changeCount
        desk.copyResult(to:board)
        try expect(desk.busy != nil && board.changeCount == initial, "批量交付验证不占用界面线程")
        board.clearContents()
        board.setString("聊天里新复制的地址", forType: .string)
        try await BatchTests.wait(desk)
        try expect(board.string(forType: .string) == "聊天里新复制的地址" &&
                   desk.hint?.contains("剪贴板") == true && desk.result == folder,
                   "检查文件夹期间不覆盖新复制的内容，可直接重试")
        desk.copyResult(to:board)
        try await BatchTests.wait(desk)
        try expect(reference()?.standardizedFileURL == folder.standardizedFileURL,"复制文件夹")
        let batch = desk.resultProvider(folder)
        let received = try await FinderDrop.urls([batch])
        try expect(received.first?.standardizedFileURL == folder.standardizedFileURL && desk.isResultDrop([batch]),
                   "结果文件夹可作为标准网址或应用内批次")
        let extra = folder.appendingPathComponent("另一个项目的附件.txt")
        try Data("private".utf8).write(to: extra)
        let before = board.changeCount
        desk.copyResult(to: board)
        try await BatchTests.wait(desk)
        try expect(desk.error != nil && board.changeCount == before,
                   "交付目录混入其他文件后，不能把整个目录放上剪贴板")
        desk.error = nil
        try expect(!desk.resultProvider(folder).hasItemConformingToTypeIdentifier(UTType.fileURL.identifier),
                   "交付目录混入其他文件后，不能拖出整个目录")
        desk.error = nil
        try FileManager.default.removeItem(at: extra)
        desk.copyResult(to: board)
        try await BatchTests.wait(desk)
        try expect(board.changeCount != before && desk.error == nil, "移走额外文件后可以重试")
        desk.reset()
        try expect(!desk.isResultDrop([batch]),"重置后旧结果不可复用")
        desk.receive([z],as:.text)
        try await BatchTests.wait(desk)
        guard let txt = desk.result else { throw DeskError("没有文字文件") }
        let extracted = try String(contentsOf: txt, encoding: .utf8)
        let original = board.changeCount
        desk.copyText(to: board)
        try expect(desk.busy != nil && board.changeCount == original, "已导出文字的读取不阻塞主线程")
        board.clearContents()
        board.setString("其他内容", forType: .string)
        try await BatchTests.wait(desk)
        try expect(board.string(forType: .string) == "其他内容", "已导出文字不覆盖其他复制操作")
        desk.copyText(to: board)
        try await BatchTests.wait(desk)
        try expect(board.string(forType: .string) == extracted, "重试得到完整文字")
        let copied = board.changeCount
        try FileManager.default.removeItem(at:txt)
        desk.copyResult(to:board)
        try await BatchTests.wait(desk)
        try expect(board.changeCount == copied && desk.error != nil,
                   "文件移走后不写入失效地址")
        print("OK  result file/folder drag providers, scoped continuation, private pasteboard and missing output")
    }
}
