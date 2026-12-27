import AppKit
import PDFKit

enum LayoutTests {
    static func run() throws {
        let f = try TestFiles()
        defer { f.clean() }
        let a = try f.pdf("Print.pdf", pages: 5)
        let pages = try PDFEngine.load(a)
        var opts = ExportOptions()
        func export(_ tool: Tool, _ dest: String, _ input: [Sheet]) throws -> PDFDocument {
            let job = ExportJob(pages: input, tool: tool, options: opts, originals: [:])
            let url = try job.execute(to: f(dest)) { _, _ in }
            return PDFDocument(url: url)!
        }
        opts.layout.pattern = .four
        let four = try export(.layout, "4合1.pdf", pages)
        try expect(four.pageCount == 2, "5 页以 4 合 1 输出两页")
        try expect(abs(four.page(at: 0)!.bounds(for: .mediaBox).width - 595) < 1, "A4 纸宽")
        for i in 0..<5 {
            let text = four.page(at: i / 4)?.string?.filter { !$0.isWhitespace } ?? ""
            try expect(text.contains("第\(i+1)页"), "拼版不丢失第 \(i+1) 页文字 \(text)")
        }
        opts.layout.pattern = .booklet
        let sides = opts.layout.plan(5)
        try expect(sides == [[nil, 0], [1, nil], [nil, 2], [3, 4]], "5 页骑马钉补白及双面顺序 \(sides)")
        try expect(opts.layout.plan(8) == [[7,0], [1,6], [5,2], [3,4]], "8 页正反顺序")
        let book = try export(.layout, "小册子.pdf", pages)
        try expect(book.pageCount == 4 && book.page(at: 3)!.bounds(for: .mediaBox).width > 840, "骑马钉横向输出")
        for pattern in LayoutPattern.allCases {
            opts.layout.pattern = pattern
            for n in 1...37 {
                let actual = opts.layout.plan(n).flatMap { $0 }.compactMap { $0 }.sorted()
                try expect(actual == Array(0..<n), "版式 \(pattern) 遗漏或重复页面")
            }
        }
        print("OK  page imposition, booklet order, padding and text")
        let joined = try export(.join, "拼接.pdf", pages)
        try expect(joined.string?.filter { !$0.isWhitespace }.contains("第5页") == true, "长页拼接保持中文字符 \(joined.string ?? "none")")
        opts.mark.numbered = true
        opts.mark.text = "审阅"
        let marked = try export(.mark, "已标注.pdf", pages)
        try expect(marked.string?.filter { !$0.isWhitespace }.contains("第5页") == true, "水印保持原文字的 Unicode")
        try expect(marked.page(at: 4)?.string?.filter { !$0.isWhitespace }.contains("5/5") == true, "添加连续页码")
        print("OK  joined and marked text mappings")
        let samples = try f.pdf("双联.pdf", pages: 2, size: CGSize(width: 600, height: 400)) { ctx,_ in
            ctx.setFillColor(NSColor.systemRed.cgColor); ctx.fill(CGRect(x: 0,y: 0,width: 210,height: 400))
            ctx.setFillColor(NSColor.systemBlue.cgColor); ctx.fill(CGRect(x: 210,y: 0,width: 390,height: 400))
        }
        let both = try PDFEngine.load(samples)
        opts.slice.cutX = 0.35
        opts.slice.reverse = true
        let halves = try export(.slice, "切开.pdf", both)
        try expect(halves.pageCount == 4 && halves.page(at: 0)?.bounds(for: .cropBox).width == 390 &&
                   halves.page(at: 1)?.bounds(for: .cropBox).width == 210, "从右向左分割，按每页的比例")
        let first = try PDFEngine.preview(Sheet(source: f("切开.pdf")), maxPixels: 600)
        let b = NSBitmapImageRep(data: first.tiffRepresentation!)!
        try expect(b.colorAt(x: 15, y: 100)!.usingColorSpace(.deviceRGB)!.blueComponent > 0.8, "右侧图像为蓝色")
        var cropped = both[0]
        cropped.crop = CGRect(x: 0.1, y: 0.2, width: 0.8, height: 0.6)
        cropped.rotateClockwise()
        opts.slice.columns = 3
        opts.slice.rows = 2
        let tiles = try export(.slice, "六格.pdf", [cropped])
        try expect(tiles.pageCount == 6, "网格分割数量")
        let tile = tiles.page(at: 3)!
        let dim = tile.bounds(for: .cropBox).applying(tile.transform(for: .cropBox)).size
        try expect(abs(dim.width - 80) < 1 && abs(dim.height - 240) < 1, "已有裁剪及旋转时的分割尺寸 \(dim)")
        print("OK  spread cuts and reverse tile order after crop and rotation")
    }
}
