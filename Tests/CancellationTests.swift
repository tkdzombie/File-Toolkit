import Foundation
import AppKit

enum CancellationTests {
    @MainActor static func run() async throws {
        let f = try TestFiles()
        defer { f.clean() }
        let fm = FileManager.default
        let partial = f("写入中取消.docx")
        let result = Task.detached {
            do {
                try OfficeWriter.package(partial,main:"word/document.xml") { package in
                    try package.xml("word/document.xml","<test/>")
                    withUnsafeCurrentTask { $0?.cancel() }
                }
                return false
            } catch is CancellationError { return true }
            catch { return false }
        }
        let stopped = await result.value
        try expect(stopped && !fm.fileExists(atPath:partial.path),"打包前收到取消，不能写出 Office 文件")
        print("OK  cancelled Office package leaves no output")
        for cancel in [true,false] {
            let completed = await Task.detached {
                let process = Process()
                let pipe = Pipe()
                defer {try? pipe.fileHandleForWriting.close()}
                process.executableURL = URL(fileURLWithPath:"/usr/bin/head")
                process.arguments = ["-c","1"]
                process.standardInput = pipe
                process.standardOutput = FileHandle.nullDevice
                process.standardError = FileHandle.nullDevice
                do {
                    try ProcessRunner.run(process,seconds:cancel ? 3 : 0.06,timeout:"测试超时") {
                        if cancel { withUnsafeCurrentTask { $0?.cancel() } }
                    }
                    return false
                } catch is CancellationError { return cancel && !process.isRunning }
                catch { return !cancel && error.localizedDescription == "测试超时" && !process.isRunning }
            }.value
            try expect(completed,"子进程收到取消或超时后必须退出")
        }
        print("OK  outstanding child processes stopped and reaped on cancellation and timeout")
        let pdf = try f.pdf("中途取消.pdf",pages:26)
        let desk = Desk()
        defer { desk.cleanup() }
        desk.busy = "正在准备"
        let workerCancelled: Bool
        do {
            _ = try await desk.background {
                await desk.cancel()
                // A renderer or an import callback may already have finished
                // before it observes cancellation on its own thread.
                return "stale preview"
            }
            workerCancelled = false
        } catch is CancellationError { workerCancelled = true }
        try expect(workerCancelled && !desk.canCancel, "用户取消时已返回的临时结果不能继续触发导出")
        desk.busy = nil
        desk.load([pdf],as:.raster)
        try await BatchTests.wait(desk)
        let source = try Data(contentsOf:pdf)
        let prior = try fm.contentsOfDirectory(atPath:f.root.path).sorted()
        let start = Date()
        desk.quickSave()
        while !desk.canCancel && desk.busy != nil && Date().timeIntervalSince(start) < 4 {
            try await Task.sleep(for:.milliseconds(4))
        }
        try expect(desk.canCancel,"导出任务应允许取消")
        try await Task.sleep(for:.milliseconds(36))
        desk.cancel()
        try await BatchTests.wait(desk)
        try expect(desk.result == nil && desk.error == nil && desk.pages.count == 26 && desk.recent.isEmpty,"取消导出后保留工作区")
        try expect(try fm.contentsOfDirectory(atPath:f.root.path).sorted() == prior,"不能发布部分图片")
        try expect(try Data(contentsOf:pdf) == source,"取消不改动原件")
        desk.options.range = "10"
        desk.quickSave()
        try await BatchTests.wait(desk)
        try expect(desk.result?.pathExtension == "jpg" && desk.error == nil,"取消后立即重试")
        print("OK  cancel an active 26-page raster job, intact input, no partial folder and retry")
    }
}
