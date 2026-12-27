import AppKit
import UniformTypeIdentifiers
import PDFKit

enum DropOrderTests {
    static func delayed(_ url:URL,ms:Int) -> NSItemProvider {
        let provider = NSItemProvider()
        provider.registerDataRepresentation(forTypeIdentifier:UTType.fileURL.identifier,visibility:.all) { complete in
            DispatchQueue.global().asyncAfter(deadline:.now() + .milliseconds(ms)) {
                complete(url.dataRepresentation,nil)
            }
            return nil
        }
        return provider
    }
    @MainActor static func run() async throws {
        let f = try TestFiles()
        defer { f.clean() }
        let a = try f.pdf("A.pdf"), b = try f.pdf("B.pdf"),c = try f.pdf("C.pdf")
        let desk = Desk()
        defer { desk.cleanup() }
        let ordered = [a,b,c,b,a,c,a,b,c,b,a,c]
        let urls = try await FinderDrop.urls(ordered.enumerated().map { delayed($0.element,ms:($0.offset*17+1)%57) })
        try expect(urls == ordered,"多文件异步解析应保留拖入次序")
        desk.receiveProviders([delayed(a,ms:300)],as:.text)
        desk.receiveProviders([delayed(b,ms:2)],as:.raster)
        desk.receive([c],as:.text)
        try expect(desk.pending.count == 2 && desk.canCancel,"取得地址前就要记录批次")
        try await BatchTests.wait(desk)
        try expect(desk.recent.map(\.lastPathComponent) == ["C.txt","B-001.jpg","A.txt"],"混合来源投递顺序 \(desk.recent.map(\.lastPathComponent)) \(desk.error ?? "")")
        print("OK  12 providers in order, slower-first drag, fast drag and an open-file event")
        let old = desk.recent
        desk.receiveProviders([delayed(b,ms:500)],as:.text)
        desk.receiveProviders([delayed(a,ms:90)],as:.raster)
        desk.cancelAll()
        try await BatchTests.wait(desk)
        try await Task.sleep(for:.milliseconds(520))
        try expect(desk.pending.isEmpty && desk.recent == old && desk.error == nil && desk.canReceive,"取消后迟到结果必须丢弃")
        desk.receiveProviders([delayed(URL(string:"https://example.invalid/file.pdf")!,ms:6)],as:.text)
        try await BatchTests.wait(desk)
        try expect(desk.error != nil && desk.recent == old && desk.result?.lastPathComponent == "C.txt","拒绝非文件 URL，原结果仍可用")
        desk.error = nil
        do {
            _ = try await FinderDrop.urls([delayed(b,ms:260)],timeout:0.04)
            throw DeskError("未报告拖入超时")
        } catch let problem as DeskError {
            try expect(problem.message.contains("时间"),"未报告拖入超时")
        }
        desk.receiveProviders([delayed(b,ms:4)],as:.text)
        try await BatchTests.wait(desk)
        try expect(desk.result?.lastPathComponent == "B.txt","错误后可立即继续")
        print("OK  cancelled late callbacks, remote URL rejection, timeout and queue reuse")
    }
}
