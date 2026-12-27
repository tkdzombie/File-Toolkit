import AppKit
import PDFKit

enum BatchTests {
    @MainActor static func wait(_ desk: Desk) async throws {
        let end = Date().addingTimeInterval(60)
        while desk.busy != nil || desk.directPending {
            guard Date() < end else { throw DeskError("任务未在限时内结束") }
            try await Task.sleep(for: .milliseconds(10))
        }
    }
    @MainActor static func run() async throws {
        let f = try TestFiles()
        defer { f.clean() }
        let fm = FileManager.default
        let folder = f("批量")
        try fm.createDirectory(at: f("批量/子目录"), withIntermediateDirectories: true)
        let a = try f.pdf("批量/第 10 页.pdf")
        let b = try f.pdf("批量/第 2 页.PDF")
        _ = try f.pdf("批量/子目录/其他.pdf")
        _ = try f.pdf("批量/.隐藏.pdf")
        try Data().write(to: f("批量/坏文件.abc"))
        try fm.createSymbolicLink(at: f("批量/链接.pdf"), withDestinationURL: a)
        let desk = Desk()
        defer { desk.cleanup() }
        desk.receive([folder])
        try await wait(desk)
        try expect(desk.error == nil && desk.quickResult, desk.error ?? "文件夹拖入应按类型自动处理")
        try expect(desk.pages.map { $0.source.resolvingSymlinksInPath() } == [b, a].map { $0.resolvingSymlinksInPath() }, "文件夹自然排序，不跟随子文件夹和链接")
        try expect(PDFDocument(url: desk.result!)?.pageCount == 2 && desk.original(desk.pages[0]).resolvingSymlinksInPath() == b.resolvingSymlinksInPath(), "只合并当前目录可读取的两份 PDF")
        print("OK  folder drop, numeric order and hidden items")
        desk.reset()
        let bad = f("错误.pdf")
        try Data([1,2,3]).write(to: bad)
        desk.load([a])
        try await wait(desk)
        let before = desk.pages.first!.id
        desk.load([b,bad])
        try await wait(desk)
        try expect(desk.error != nil && desk.pages.count == 1 && desk.pages.first?.id == before, "追加损坏文件时编辑现场不变")
        desk.error = nil
        desk.load([b])
        try await wait(desk)
        try expect(desk.pages.count == 2, "出错后仍可继续")
        print("OK  import rollback and retry")
        desk.reset()
        desk.receive([b], as: .text)
        desk.receive([a], as: .raster)
        desk.receive([a], as: .text)
        try await wait(desk)
        try expect(desk.recent.prefix(3).map(\.pathExtension) == ["txt", "jpg", "txt"], "连续投递不能漏单或用错工具")
        try expect(desk.recent.prefix(3).allSatisfy { fm.fileExists(atPath: $0.path) }, "最近结果指向真实文件")
        try expect(desk.result?.lastPathComponent == "第 10 页.txt", "按投递顺序执行")
        print("OK  rapid consecutive drops, per-request tool and result history")
        desk.reset()
        let previous = desk.recent
        desk.receive([a,b], as: .raster)
        desk.receive([b], as: .text)
        desk.cancelAll()
        try await wait(desk)
        try expect(desk.pending.isEmpty && desk.recent == previous && !desk.canCancel, "停止队列后不应继续处理")
        desk.receive([a], as: .text)
        try await wait(desk)
        try expect(desk.result != nil && desk.recent != previous, "停止后允许重新投递")
        print("OK  stop queue and reuse")
    }
}
