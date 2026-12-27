import AppKit
import CoreText
import PDFKit

enum HybridTests {
    static func mixed(_ f: TestFiles) throws -> Sheet {
        let ctx = CGContext(data: nil, width: 1200, height: 1400, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 1200, height: 1400))
        func draw(_ line: String, _ c: CGContext, x: Int, y: Int, size: CGFloat) {
            c.setFillColor(CGColor(gray: 0, alpha: 1))
            c.textPosition = CGPoint(x: x, y: y)
            CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: line, attributes: [
                .font: NSFont(name: "PingFangSC-Regular", size: size)!
            ])), c)
        }
        draw("Statement 2026", ctx, x: 45, y: 1130, size: 84)
        draw("电子文档识别", ctx, x: 45, y: 850, size: 82)
        let image = ctx.makeImage()!
        let pdf = try f.pdf("混合.pdf", size: CGSize(width: 420, height: 640)) { c, _ in
            c.draw(image, in: CGRect(x: 10, y: 30, width: 400, height: 467))
            draw("HEADER 517", c, x: 26, y: 572, size: 24)
        }
        return Sheet(source: pdf)
    }
    @MainActor static func run() throws {
        let f = try TestFiles()
        defer { f.clean() }
        let sheet = try mixed(f)
        func check(_ value: String) throws {
            let compact = value.filter { !$0.isWhitespace }
            try expect(compact.components(separatedBy: "HEADER517").count == 2 &&
                       compact.contains("Statement2026") && compact.contains("电子文档"), "遗漏扫描正文或重复页眉 \(value)")
        }
        try check(try TextEngine.text([sheet]))
        let framed = f("嵌套扫描件.pdf")
        try LayoutOptions(pattern:.fit).write([sheet],to:framed)
        try check(try TextEngine.text([Sheet(source:framed)]))
        let pdf = f("可搜索.pdf")
        let page = try f.pdf("原生.pdf")
        try TextEngine.searchable([sheet, Sheet(source: page)], to: pdf)
        let opened = PDFDocument(url: pdf)!
        try check(opened.page(at: 0)?.string ?? "")
        try expect(opened.page(at: 1)?.string?.contains("页") == true, "原生文字层不应变成部首")
        let rect = opened.findString("Statement", withOptions: []).first?.bounds(for: opened.page(at: 0)!) ?? .zero
        try expect((395...445).contains(rect.midY), "OCR 文字坐标错位 \(rect)")
        var cropped = sheet
        cropped.crop = CGRect(x: 0, y: 0, width: 1, height: 0.18)
        let title = try TextEngine.text([cropped])
        try expect(title.contains("HEADER") && !title.contains("Statement"), "正文在裁剪框外")
        print("OK  hybrid page OCR, native text deduplication, searchable layer placement and crop")
        let desk = Desk()
        defer { desk.cleanup() }
        desk.pages = [sheet]
        desk.selected = sheet.id
        desk.changeTool(.text)
        let revised = "核对后\t金额\n合计\t0052"
        desk.setCorrection(revised, id: sheet.id)
        let edited = try desk.job().execute(to: f("校对.txt")) { _,_ in }
        try expect(try String(contentsOf: edited, encoding: .utf8) == revised, "更正后的文字应原样导出")
        desk.changeTool(.xlsx)
        let checked = try desk.job().execute(to: f("校对.xlsx")) { _,_ in }
        let xml = try officePart(checked, "xl/worksheets/sheet1.xml")
        try expect(xml.contains("0052") && xml.contains(#"r="B2""#), "校对内容保留单元格")
        desk.undo()
        try expect(desk.current?.correction == nil, "撤销校对")
        desk.redo()
        try expect(desk.current?.correction == revised, "重做校对")
        desk.setCrop(cropped.crop, for: sheet.id)
        try expect(desk.current?.correction == nil, "裁剪后不应泄漏之前的文字")
        desk.undo()
        desk.applyNote(PageNote(kind: .cover, box: Sheet.full), on: sheet.id)
        try expect(desk.current?.correction == nil, "遮盖后不应泄漏之前的文字")
        desk.undo()
        desk.rotate(sheet.id)
        try expect(desk.current?.correction == nil, "改变方向后重新识别")
        let forced = try TextEngine.text([sheet], forceOCR: true)
        try expect(forced.contains("Statement"), "可忽略原生文字层重新识别")
        print("OK  page correction, undo, spreadsheet reuse and clearing stale text after visual edits")
        let table = "内部编号\tPRIVATE-182\t版本 03\n名称\t数量\t单位\n牛皮纸袋\t105\t只"
        let style = ProofText.paragraph(table)
        let stops = style.tabStops.map(\.location)
        try expect(stops.count >= 2 && stops[0] > 67 && stops[1] - stops[0] >= 100 && stops[1] < 285,
                   "校对栏的制表位要留出字间距 \(stops)")
    }
}
