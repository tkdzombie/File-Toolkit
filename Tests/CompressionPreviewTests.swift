import Foundation
import PDFKit

enum CompressionPreviewTests {
    @MainActor static func run() async throws {
        let f = try TestFiles()
        defer { f.clean() }
        let a = f("样张.pdf")
        EffectsTests.fixture(a,image:true)
        let b = try f.pdf("正文.pdf")
        let desk = Desk()
        defer { desk.cleanup() }
        desk.load([a,b],as:.compress)
        try await BatchTests.wait(desk)
        desk.options.compression = 3
        desk.options.pdfLimitKB = 100
        desk.previewSize()
        try await BatchTests.wait(desk)
        guard let proof = desk.compressed, let sample = proof.pages[desk.pages[0].id] else { throw DeskError(desk.error ?? "压缩预览失败") }
        try expect(proof.pages.count == 3 && proof.bytes < 200000 && desk.result == nil,"按文件预览")
        try expect(proof.pages[desk.pages[2].id]?.source != sample.source,"批量各自预览")
        let bytes = try Data(contentsOf:sample.source)
        desk.quickSave()
        try await BatchTests.wait(desk)
        let actual = desk.result!.appendingPathComponent("样张-压缩.pdf")
        try expect(try Data(contentsOf:actual)==bytes,"导出应复用核对过的文件")
        desk.options.compression = -1
        try expect(desk.compressed == nil,"模式改变不能复用旧结果")
        desk.previewSize()
        try await BatchTests.wait(desk)
        try expect(desk.compressed != nil,"第二次预览")
        desk.rotate(desk.pages[1].id)
        try expect(desk.compressed == nil,"页面变化不能复用旧结果")
        desk.undo()
        desk.options.compression = 3
        desk.previewSize()
        try await BatchTests.wait(desk)
        let changed = desk.compressed!.pages[desk.pages[1].id]!.source
        try Data("替换".utf8).write(to:changed,options:.atomic)
        try reject("损坏的试算文件不应流向输出") { _ = try desk.job().execute(to:f.root){ _,_ in } }
        print("OK  actual compression previews, exact reuse and invalidation across batch, options, page & cache changes")
    }
}
