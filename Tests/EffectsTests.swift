// ./test.sh effects
import AppKit
import PDFKit
import CoreText

enum EffectsTests {
    static func fixture(_ file: URL, image: Bool) {
        var box = CGRect(x: 0, y: 0, width: 600, height: 800)
        let data = NSMutableData()
        let ctx = CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &box, nil)!
        let line = CTLineCreateWithAttributedString(NSAttributedString(
            string: "文档测试 FileToolkit", attributes: [.font: NSFont.systemFont(ofSize: 22)]))
        ctx.beginPDFPage(nil)
        if image {
            let width = 2000, height = 2600
            let raster = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                   bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)!
            let pixels = raster.data!.assumingMemoryBound(to: UInt8.self)
            var seed: UInt32 = 1
            for i in 0..<(width * height) {
                seed = 1664525 &* seed &+ 1013904223
                pixels[i] = 192 + UInt8(seed >> 26)
            }
            ctx.draw(raster.makeImage()!, in: CGRect(x: 25, y: 65, width: 550, height: 650))
        }
        ctx.textPosition = CGPoint(x: 40, y: 735)
        CTLineDraw(line, ctx)
        ctx.endPDFPage()
        ctx.beginPDFPage(nil)
        ctx.setFillColor(CGColor(gray: 0.85, alpha: 1))
        ctx.fill(CGRect(x: 40, y: 50, width: 510, height: 670))
        ctx.textPosition = CGPoint(x: 55, y: 670)
        CTLineDraw(line, ctx)
        ctx.endPDFPage()
        ctx.closePDF()
        let document = PDFDocument(data: data as Data)!
        let page = document.page(at: 1)!
        page.rotation = 90
        page.setBounds(CGRect(x: 40, y: 50, width: 510, height: 670), for: .cropBox)
        precondition(document.write(to: file))
    }

    static func main() throws {
        let manager = FileManager.default
        let folder = manager.temporaryDirectory.appendingPathComponent("Effects-\(UUID().uuidString)")
        try manager.createDirectory(at: folder, withIntermediateDirectories: false)
        defer {
            if CommandLine.arguments.contains("--keep") { print(folder.path) }
            else { try? manager.removeItem(at: folder) }
        }
        func file(_ name: String) -> URL { folder.appendingPathComponent(name + ".pdf") }
        func size(_ file: URL) -> Int { try! file.resourceValues(forKeys: [.fileSizeKey]).fileSize! }
        func verify(_ file: URL) -> PDFDocument {
            let pdf = PDFDocument(url: file)!
            precondition(pdf.pageCount == 2)
            let second = pdf.page(at: 1)!
            let box = second.bounds(for: .cropBox).applying(second.transform(for: .cropBox))
            precondition(box.width == 670 && box.height == 510, "Unexpected page dimensions: \(box)")
            precondition(pdf.page(at: 0)!.string!.contains("FileToolkit"))
            return pdf
        }

        let input = file("input")
        fixture(input, image: true)
        let original = try Data(contentsOf: input)
        var previous = original.count
        for level in 0...2 {
            let output = file("level-\(level)")
            try PDFEffects.compress(input, to: output, level: level)
            let pdf = verify(output)
            precondition(pdf.string!.contains("文档测试"))
            print("level \(level)   \(original.count) → \(size(output)) bytes   retained Chinese and English")
            precondition(size(output) <= previous)
            previous = size(output)
        }
        precondition(previous < original.count)
        let plain = file("plain")
        fixture(plain, image: false)
        let small = file("small")
        try PDFEffects.compress(plain, to: small, level: 1)
        precondition(size(small) <= size(plain))
        _ = verify(small)

        for (name, text, tiled, numbered) in [
            ("single", "内部资料", false, false),
            ("grid", "仅供审阅", true, true),
            ("footer", "", false, true)
        ] {
            let target = file(name)
            try PDFEffects.mark(plain, to: target, text: text, opacity: 0.38, tiled: tiled, numbered: numbered)
            let pdf = verify(target)
            for index in 0...1 {
                let content = pdf.page(at: index)!.string!.filter { !$0.isWhitespace }
                precondition(content.contains("FileToolkit"), content)
                if !text.isEmpty { precondition(content.contains(text), content) }
                precondition(content.contains("\(index+1)/2") == numbered, content)
            }
            print("OK  \(name)  text, page count and dimensions")
        }
        let unchanged = file("unchanged")
        try PDFEffects.mark(plain, to: unchanged, text: "", opacity: 0.5, tiled: false, numbered: false)
        let matches = try Data(contentsOf: unchanged) == Data(contentsOf: plain)
        precondition(matches)
        do {
            try PDFEffects.compress(input, to: input, level: 0)
            fatalError("Existing file overwritten")
        } catch {}
        let after = try Data(contentsOf: input)
        precondition(after == original)
    }
}
