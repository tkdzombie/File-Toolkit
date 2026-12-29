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
        guard let recovery = desk.failedImport else { throw DeskError("未保留出错清单") }
        try expect(recovery.files == [b,bad] && !desk.retryImport(recovery, excluding: [0,1]),
                   "清单保持顺序，不能提交空选择")
        try expect(desk.retryImport(recovery, excluding: [1]) && !desk.retryImport(recovery),
                   "只重试勾选的文件，防止重复追加")
        try await wait(desk)
        try expect(desk.pages.count == 2 && desk.pages.first?.id == before && desk.pages.last?.source == b &&
                   desk.failedImport == nil && desk.error == nil, "出错后仍可继续，不丢原先的编辑")
        print("OK  import rollback and retry")
        desk.reset()
        let inbox = f("报销清单")
        try fm.createDirectory(at: inbox, withIntermediateDirectories: true)
        let receipt = try f.pdf("报销清单/1.pdf")
        let offline = f("报销清单/2.pdf")
        try Data([1,2,3]).write(to: offline)
        let last = try f.pdf("报销清单/10.pdf")
        desk.receive([inbox], as: .organize)
        desk.receive([a], as: .crop)
        try await wait(desk)
        guard let damaged = desk.failedImport else { throw DeskError("未保留文件夹清单") }
        try expect(damaged.files.map(\.lastPathComponent) == ["1.pdf","2.pdf","10.pdf"] &&
                   desk.pending.count == 1 && desk.result == nil, "整批回滚并守住等待队列")
        try expect(desk.retryImport(damaged, excluding: [1]), "允许仅重读选中的两份")
        try await wait(desk)
        try expect(desk.pages.map { $0.source.resolvingSymlinksInPath() } == [receipt,last].map { $0.resolvingSymlinksInPath() },
                   desk.error ?? "仅保留其余两份，次序不变")
        try expect(!desk.home && desk.pending.count == 1 && desk.result == nil &&
                   (try fm.contentsOfDirectory(atPath: inbox.path).count == 3),
                   "清单有变时必须先预览，不能自动交付不完整文件")
        desk.reset()
        desk.resumeQueue()
        try await wait(desk)
        try expect(desk.tool == .crop && desk.current?.source == a && desk.pending.isEmpty, "后续任务只执行一次")
        desk.reset()
        desk.receive([offline], as: .text)
        try await wait(desk)
        guard let pending = desk.failedImport else { throw DeskError("单个失效文件也应支持重试") }
        try Data(contentsOf: receipt).write(to: offline)
        try expect(desk.retryImport(pending), "文件恢复后可直接重试")
        try await wait(desk)
        try expect(desk.result?.lastPathComponent == "2.txt" && desk.quickResult && desk.failedImport == nil,
                   "原样重试保留自动导出偏好与工具")
        print("OK  failed folder selection, preview after omissions, paused queue and restored files")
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
        desk.reset()
        let queued = try f.pdf("第三项.pdf")
        let skipped = try f.pdf("误拖.pdf")
        desk.receive([a], as: .crop)
        desk.receive([b], as: .text)
        desk.receive([skipped], as: .text)
        desk.receive([queued], as: .raster)
        try await wait(desk)
        try expect(desk.pending.count == 3 && desk.tool == .crop && !desk.home,
                   "手动裁剪前不抢跑队列")
        let held = desk.pending
        try expect(held[1].summary.contains("误拖.pdf"), "可根据原件名称确认等待项")
        desk.removePending(held[1].id)
        desk.prioritize(held[2].id)
        desk.removePending(held[1].id)
        try expect(desk.pending.map(\.id) == [held[2].id, held[0].id] && desk.current?.source == a,
                   "排队项可移除、优先，重复回调不会误删下一项")
        desk.requestHome()
        try await wait(desk)
        try expect(desk.pending.isEmpty && desk.recent[1].lastPathComponent.hasPrefix("第三项") &&
                   !fm.fileExists(atPath: f("误拖.txt").path), "按调整后的顺序完成剩余任务")
        print("OK  pause behind manual edits, remove one queued file and prioritize another")
        try await changedAfterConfirmation(f)
        try interruptedBatch(f)
    }

    @MainActor private static func changedAfterConfirmation(_ f: TestFiles) async throws {
        let source = try f.pdf("订单明细.pdf")
        let original = try Data(contentsOf: source)
        let target = f("订单明细.csv")
        let synced = Data("同步后的新版本".utf8)
        let desk = Desk()
        defer { desk.cleanup() }
        var page = try PDFEngine.load(source)[0]
        page.tableCorrection = "订单号\t金额\n227\t125"
        var options = ExportOptions()
        options.worksheets.tablesOnly = true
        let job = ExportJob(pages: [page], tool: .csv, options: options, originals: [source: source])
        for existed in [true, false] {
            if existed { try Data("旧表格".utf8).write(to: target) }
            else { try FileManager.default.removeItem(at: target) }
            desk.save(job, to: target)
            // Both calls run on the main actor before the queued export starts.
            // No sleep or machine-dependent OCR timing is needed.
            try synced.write(to: target, options: .atomic)
            try await wait(desk)
            try expect(try Data(contentsOf: target) == synced, "保存确认后更新或新建的文件不能被覆盖")
            try expect(desk.error != nil && desk.result == nil && desk.recent.isEmpty, "冲突时不可报告导出成功")
            desk.error = nil
        }
        let retry = try job.automaticDestination(in: f.root)
        let extra = f("重复确认.csv")
        desk.save(job, to: retry, replace: false)
        desk.save(job, to: extra, replace: false)
        try await wait(desk)
        try expect(!FileManager.default.fileExists(atPath: extra.path) && desk.recent.count == 1,
                   "同一次保存重复提交不得产生额外文件或打乱忙碌状态")
        try expect(desk.result == retry && retry.lastPathComponent == "订单明细 (2).csv" && desk.recent == [retry],
                   desk.error ?? "冲突后重试应另存一份")
        try expect(try String(contentsOf: retry, encoding: .utf8).contains("227") &&
                   Data(contentsOf: target) == synced && Data(contentsOf: source) == original, "保留原件和同步结果")
        print("OK  save confirmation protects synced CSVs, single-flight retry uses a free name")
    }

    private static func interruptedBatch(_ f: TestFiles) throws {
        let fm = FileManager.default
        let target = f("交付"), moved = f("原交付目录")
        for folder in [target, f("甲"), f("乙")] { try fm.createDirectory(at: folder, withIntermediateDirectories: false) }
        let sources = try [f.pdf("甲/合同.pdf"), f.pdf("乙/合同.pdf", pages: 2)]
        let originals = try sources.map { try Data(contentsOf: $0) }
        var options = ExportOptions()
        options.grouping = .perSource
        let job = ExportJob(pages: try sources.flatMap { try PDFEngine.load($0) }, tool: .organize,
                            options: options, originals: [:])
        var names = [String]()
        try reject("保存位置中途变更必须撤回整批") {
            _ = try job.execute(to: target, ordered: { names = $0 }) { n, total in
                if n == total {
                    try? fm.moveItem(at: target, to: moved)
                    try? fm.createDirectory(at: target, withIntermediateDirectories: false)
                }
            }
        }
        try expect(try names.isEmpty && fm.contentsOfDirectory(atPath: moved.path).isEmpty &&
                   fm.contentsOfDirectory(atPath: target.path).isEmpty, "发布失败不得交付清单或部分文件")
        let folder = try job.execute(to: target, ordered: { names = $0 }) { _,_ in }
        try expect(names == ["合同-整理.pdf","合同-整理 (2).pdf"], "跨目录同名文件应按顺序另存")
        try expect(try names.map { try Data(contentsOf: folder.appendingPathComponent($0)) } == originals &&
                   sources.map { try Data(contentsOf: $0) } == originals, "重试后逐份核对内容和原件")
        print("OK  no receipts after a directory swap, same-name batch retries preserve every original")
    }
}
