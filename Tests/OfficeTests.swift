// ./test.sh office
import AppKit
import PDFKit

enum OfficeTests {
    static func main() throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent("FileToolkit-office-\(UUID().uuidString)")
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        let keep = CommandLine.arguments.contains("--keep")
        defer { if !keep { try? fm.removeItem(at: folder) } }
        if keep { print(folder.path) }
        let workbook = folder.appendingPathComponent("表格.xlsx")
        let slides = folder.appendingPathComponent("演示.pptx")
        let pdf = folder.appendingPathComponent("表格.pdf")
        let result = folder.appendingPathComponent("演示.pdf")
        let tables = [[["城市","代码","数值"], ["北京","0012","=2+2"], ["杭州","<符号>&","-123"]],
                      [["第二页", "字面值"], ["深圳", "+1+2"]]]
        try OfficeWriter.workbook(tables, to: workbook)
        try WordConverter.convert(workbook, to: pdf)
        let text = PDFDocument(url: pdf)?.string?.filter { !$0.isWhitespace } ?? ""
        precondition(text.contains("北京0012=2+2") && text.contains("深圳+1+2") && text.contains("<符号>&"), text)
        var pages = try PDFEngine.load(pdf)
        precondition(pages.count == 2)
        pages[1].turns = 1
        try OfficeWriter.slides(pages, to: slides)
        try WordConverter.convert(slides, to: result)
        let rendered = try PDFEngine.load(result)
        precondition(rendered.count == 2)
        for page in rendered {
            let img = try PDFEngine.preview(page, maxPixels: 512)
            let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil)!
            precondition(cg.width < cg.height)
            var pixels = [UInt8](repeating: 255, count: 512*512)
            pixels.withUnsafeMutableBytes { b in
                let ctx = CGContext(data: b.baseAddress, width: 512, height: 512, bitsPerComponent: 8,
                                    bytesPerRow: 512, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)!
                ctx.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
            }
            precondition(pixels.filter { $0 < 220 }.count > 20, "Blank slide")
        }
        do {
            try OfficeWriter.slides(pages, to: slides)
            fatalError("Existing destination was overwritten")
        } catch {}
        print("OK  XLSX → PDF → PPTX → PDF, Chinese text, formulas as literals, portrait and rotated pages")
    }
}
