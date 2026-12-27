import PDFKit
import AppKit

enum SlideTests {
    static func run() throws {
        let f = try TestFiles()
        defer { f.clean() }
        let sheet = try TableTests.sample(f)
        func deck(_ input: [Sheet], name: String, editable: Bool) throws -> URL {
            var opts = ExportOptions()
            opts.editableSlides = editable
            return try ExportJob(pages: input, tool: .pptx, options: opts, originals: [:]).execute(to: f(name)) { _, _ in }
        }
        let doc = try deck([sheet], name: "演示.pptx", editable: true)
        let xml = try officePart(doc, "ppt/slides/slide1.xml")
        try expect(xml.contains("<a:t>标签纸</a:t>") && xml.contains("A &amp; B") &&
                   xml.contains("<a:t>End of table</a:t>"), "PPT 文字层缺失")
        try expect(xml.contains("<p:pic>") && xml.contains(#"txBox="1""#), "保留插图与独立文本框")
        let result = f("回读.pdf")
        try WordConverter.convert(doc, to: result)
        let visible = PDFDocument(url: result)?.string?.filter { !$0.isWhitespace } ?? ""
        try expect(visible.contains("标签纸") && visible.contains("Endoftable"), "LibreOffice 导入文字错误 \(visible)")
        var page = sheet
        page.crop = CGRect(x: 0, y: 0, width: 1, height: 0.5)
        page.rotateClockwise()
        let edited = try deck([page], name: "选区.pptx", editable: true)
        let boxes = try officePart(edited, "ppt/slides/slide1.xml")
        try expect(boxes.contains("标签纸") && !boxes.contains("End of table") && boxes.contains(#"rot="5400000""#), "旋转、裁剪后的文字位置")
        let fixed = try deck([sheet], name: "原版.pptx", editable: false)
        try expect(try !officePart(fixed, "ppt/slides/slide1.xml").contains("<a:t>"), "原版 PPT 保留整页图像模式")
        print("OK  editable slide text, clipping and rotation, Office round-trip and original appearance option")
    }
}
