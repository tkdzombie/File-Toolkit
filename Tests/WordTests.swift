import Foundation
import PDFKit

enum WordTests {
    static func main() throws {
        let fm = FileManager.default
        if fm.isExecutableFile(atPath: ".build/office/LibreOffice.app/Contents/MacOS/soffice") {
            try expect(WordConverter.engineName == "内置 LibreOffice", "内置组件应先于已安装的 Office 启用")
        }
        print("Engine  \(WordConverter.engineName)")
        let folder = fm.temporaryDirectory.appendingPathComponent("Word Tests \(UUID().uuidString)")
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: folder) }
        let text = folder.appendingPathComponent("例子.txt")
        try "中文文档测试\n".write(to: text, atomically: true, encoding: .utf8)

        for ext in ["docx", "doc"] {
            let source = folder.appendingPathComponent("中文 100% #1.\(ext)")
            let result = folder.appendingPathComponent("结果 \(ext).pdf")
            let generator = Process()
            generator.executableURL = URL(fileURLWithPath: "/usr/bin/textutil")
            generator.arguments = ["-convert", ext, "-font", "PingFang SC", "-fontsize", "24",
                                   "-output", source.path, text.path]
            try generator.run()
            generator.waitUntilExit()
            precondition(generator.terminationStatus == 0)
            let original = try Data(contentsOf: source)

            try WordConverter.convert(source, to: result)
            let doc = PDFDocument(url: result)
            let contents = doc?.string?.filter { !$0.isWhitespace } ?? ""
            precondition(doc?.pageCount == 1)
            precondition(contents.contains("中文文档测试"), contents)
            // Text extraction alone can succeed even when an embedded font is blank.
            let page = CGPDFDocument(result as CFURL)!.page(at: 1)!
            let blank = [UInt8](repeating: 255, count: 1000 * 1000)
            var rendered = blank
            rendered.withUnsafeMutableBytes { buffer in
                let ctx = CGContext(data: buffer.baseAddress, width: 1000, height: 1000,
                                    bitsPerComponent: 8, bytesPerRow: 1000,
                                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)!
                ctx.drawPDFPage(page)
            }
            precondition(rendered.filter { $0 < 170 }.count > 100, "Missing Chinese glyphs")
            let bytes = try Data(contentsOf: result)
            do {
                try WordConverter.convert(source, to: result)
                fatalError("Expected rejection for existing file")
            } catch {}
            let unchanged = try Data(contentsOf: result) == bytes && Data(contentsOf: source) == original
            precondition(unchanged)
            print("OK  \(ext) -> PDF, \(bytes.count) bytes, \(contents)")
        }

        let bad = folder.appendingPathComponent("错误.docx")
        let result = folder.appendingPathComponent("错误.pdf")
        try Data("invalid".utf8).write(to: bad)
        do {
            try WordConverter.convert(bad, to: result)
            fatalError("Expected rejection for corrupt document")
        } catch {
            precondition(!fm.fileExists(atPath: result.path))
            print("OK  Corrupt document rejected")
        }
    }
}
