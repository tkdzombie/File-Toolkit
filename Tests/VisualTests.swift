import AppKit
import PDFKit

enum VisualTests {
    @MainActor static func run() throws {
        let f = try TestFiles()
        defer { f.clean() }
        func draw(_ ctx:CGContext) {
            ctx.setFillColor(CGColor(gray:0,alpha:1))
            ctx.fill(CGRect(x:20,y:410,width:120,height:40))
        }
        let a = try f.pdf("版本A.pdf",pages:2) { ctx,_ in draw(ctx) }
        let b = try f.pdf("版本B.pdf",pages:3) { ctx,i in
            draw(ctx)
            if i == 1 {
                ctx.setFillColor(CGColor(red:0.7,green:0.2,blue:0.2,alpha:1))
                ctx.fill(CGRect(x:170,y:320,width:20,height:15))
            }
        }
        let pages = try PDFEngine.load(a) + PDFEngine.load(b)
        let job = ExportJob(pages:pages,tool:.visual,options:.init(),originals:[:])
        let pair = job.comparisonSides!
        let initial = try VisualComparison.page(pair,at:0,tolerance:20)
        try expect(initial.blocks.isEmpty && !initial.resized,"相同页面无差异")
        let reference = NSBitmapImageRep(cgImage:initial.left!)
        let pixel = reference.colorAt(x:140,y:230)!.usingColorSpace(.sRGB)!
        try expect(pixel.redComponent < 0.02,"页面内容必须真实绘制，不能两面都空白")
        let cache = PDFEngine.Documents()
        defer { withExtendedLifetime(cache) {} }
        let retained = try cache.page(for:pages[0])
        try expect(retained.document != nil,"绘制的 PDF 页应有关联文档")
        let next = try VisualComparison.page(pair,at:1,tolerance:20)
        try expect(!next.blocks.isEmpty && next.blocks.contains(where:{ $0.contains(CGPoint(x:0.5,y:0.34)) }),"差异区域定位 \(next.blocks.prefix(3))")
        try expect(next.blocks.allSatisfy({ $0.minX > 0.42 && $0.maxX < 0.58 && $0.minY > 0.27 && $0.maxY < 0.42 }),"不应误标其他区域")
        let extra = try VisualComparison.page(pair,at:2,tolerance:20)
        try expect(extra.left == nil && extra.right != nil,"追加页保留位置")
        let target = try job.execute(to:f("视觉对比.pdf")) { _,_ in }
        guard let output = PDFDocument(url:target) else { throw DeskError("无法读取对比文件") }
        try expect(output.pageCount == 3 && output.page(at:1)!.bounds(for:.mediaBox).width > 1100,"比对全部页面并保留新增页")
        try expect(output.string?.contains("版本A") == true && output.string?.contains("版本B") == true,"标明文件名")
        try expect(job.pagedPreview(focus:pages.last!.id,position:nil)?.number == 2,"最后一页定位新增页")
        let desk = Desk()
        defer { desk.cleanup() }
        desk.pages = [pages[0]]; desk.selected = pages[0].id
        desk.changeTool(.layout)
        desk.options.layout.pattern = .booklet
        let one = try desk.job().pagedPreview(focus:pages[0].id,position:nil)!
        try expect(one.total == 2 && one.number == 0,"单页小册子的第二面留白")
        desk.showProofSide(1)
        let blank = try desk.job().pagedPreview(focus:pages[0].id,position:desk.proofIndex)!
        try expect(blank.number == 1 && blank.request.position == 2,"可以查看全空白的一面")
        _ = try blank.request.render()
        desk.changeTool(.cards)
        desk.options.cards.template = .inch
        desk.options.cards.stock = .fourBySix
        desk.options.cards.copies = 21
        let copies = try desk.job().pagedPreview(focus:pages[0].id,position:nil)!
        try expect(copies.total > 1,"多份照片分页")
        desk.showProofSide(copies.total-1)
        try expect(desk.proofIndex == copies.total-1,"支持查看同源照片的末页")
        desk.options.cards.copies = 2
        try expect(desk.proofIndex == nil,"修改版式后重置物理页")
        desk.pages = pages
        desk.changeTool(.layout)
        desk.options.grouping = .perSource
        desk.options.layout.pattern = .two
        let byFile = try desk.job().pagedPreview(focus:pages[3].id,position:nil)!
        try expect(byFile.number == 1 && byFile.total == 3 && byFile.request.position == 1,"按文件跨组翻页")
        desk.showProofSide(2)
        try expect(desk.selected == pages[4].id, "右翻同步选中源页面")
        print("OK  visual difference bounds, whole document/extra page report, booklet, repeated photos and grouped proof navigation")
    }
}
