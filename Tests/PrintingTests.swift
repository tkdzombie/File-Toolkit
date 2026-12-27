import AppKit
import PDFKit

enum PrintingTests {
    @MainActor static func run() throws {
        let f = try TestFiles()
        defer { f.clean() }
        let a = try f.pdf("Z-original.pdf", pages:3)
        let b = try f.pdf("A-source.pdf", pages:1)
        let pages = try PDFEngine.load(a)+PDFEngine.load(b)
        var opts = ExportOptions()
        opts.grouping = .perSource
        let job = ExportJob(pages:pages,tool:.layout,options:opts,originals:[:])
        let scratch = try Scratch()
        defer { scratch.clean() }
        let file = try job.printProof(in:scratch)
        let result = PDFDocument(url:file)!
        try expect(result.pageCount == 3, "按文件拼版应排成三页")
        try expect(result.page(at:0)?.string?.contains("Z-original") == true &&
                   result.page(at:2)?.string?.contains("A-source") == true, "打印顺序应跟随页面")
        let printOp = try Printing.operation(result,tool:.layout)
        try expect(printOp.showsPrintPanel, "必须显示系统打印面板")
        try expect(abs(printOp.printInfo.paperSize.width - 842)<1 && abs(printOp.printInfo.paperSize.height - 595)<1,
                   "纸张方向错误 \(printOp.printInfo.paperSize)")
        let existing = try FileManager.default.contentsOfDirectory(atPath:f.root.path)
        try expect(existing.count == 2, "打印预览不在原件旁创建额外文件")
        print("OK  ordered grouped printing, paper orientation, confirmation panel and clean source folder")
    }
}
