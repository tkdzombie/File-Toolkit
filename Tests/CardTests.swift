import AppKit
import PDFKit

enum CardTests {
    static func run() throws {
        let f = try TestFiles()
        defer { f.clean() }
        let source = try CutoutTests.sample(f("圆形.png"))
        var settings = ExportOptions()
        settings.cards.template = .card
        let cards = settings.cards.layout(3)
        try expect(cards.map({ $0.map(\.index) }) == [[0,1],[2]], "每张纸排正反两面")
        let mm: CGFloat = 72/25.4
        let first = cards[0][0].box
        try expect(abs(first.width/mm - 85.6)<0.001 && abs(first.height/mm-53.98)<0.001,"卡片实际尺寸")
        try expect(abs(first.midX/mm-105)<0.001 && first.minY > cards[0][1].box.maxY, "中心对齐与前后顺序")
        let inputs = [source,source.duplicate(),source.duplicate()]
        let job = ExportJob(pages:inputs,tool:.cards,options:settings,originals:[:])
        let output = try job.execute(to:f("卡片.pdf")) { _,_ in }
        try expect(PDFDocument(url:output)?.pageCount == 2,"3 张卡片排成 2 页")
        settings.cards.template = .inch
        settings.cards.stock = .fourBySix
        settings.cards.copies = 9
        let sheets = settings.cards.layout(2)
        let bounds = CGRect(origin:.zero,size:settings.cards.paper)
        try expect(sheets.flatMap { $0 }.map(\.index) == Array(repeating:0,count:9) + Array(repeating:1,count:9),"份数与顺序错误")
        for side in sheets {
            for (i, item) in side.enumerated() {
                try expect(bounds.contains(item.box) && abs(item.box.width/mm - 25) < 0.001 &&
                           abs(item.box.height/mm - 35) < 0.001,"一寸照片纸张尺寸不符")
                for j in 0..<i { try expect(!item.box.intersects(side[j].box), "多个照片重叠") }
            }
        }
        let photos = ExportJob(pages:Array(inputs.prefix(2)),tool:.cards,options:settings,originals:[:])
        let url = try photos.execute(to:f("一寸.pdf")) { _,_ in }
        let page = PDFDocument(url:url)!.page(at:0)!
        let paper = page.bounds(for:.mediaBox)
        try expect(abs(paper.width - 432)<0.02 && abs(paper.height - 288)<0.02, "6 英寸相纸尺寸错误 \(paper)")
        try expect(photos.outputCount(Array(inputs.prefix(2))) == sheets.count, "页数估计和结果一致")
        print("OK  correct physical size, front/back pairing, copies and 4×6 inch print sheets")
    }
}
