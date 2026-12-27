import AppKit
import PDFKit

enum TableVisionTests {
    static func sample(_ url:URL) throws {
        let ctx = CGContext(data:nil,width:2048,height:2160,bitsPerComponent:8,bytesPerRow:0,
                            space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.scaleBy(x:4,y:4)
        ctx.setFillColor(CGColor(gray:1,alpha:1))
        ctx.fill(CGRect(x:0,y:0,width:512,height:540))
        ctx.setStrokeColor(CGColor(gray:0,alpha:1)); ctx.setLineWidth(0.7)
        func line(_ a:CGPoint,_ b:CGPoint) { ctx.move(to:a);ctx.addLine(to:b);ctx.strokePath() }
        func text(_ s:String,_ x:CGFloat,_ y:CGFloat) {
            ctx.textPosition = CGPoint(x:x,y:y)
            let attr = NSAttributedString(string:s,attributes:[.font:NSFont(name:"PingFangSC-Regular",size:16)!])
            CTLineDraw(CTLineCreateWithAttributedString(attr),ctx)
        }
        text("物料清单 Inventory",40,494)
        for i in 0..<10 {
            let y = CGFloat(455-i*38)
            line(CGPoint(x:35,y:y),CGPoint(x:475,y:y))
            if i == 9 { continue }
            let fields = i == 0 ? ["物料名称","数量","单价"] : ["文件夹 \(i)",i == 3 ? "" : "\(423+i)","\(12+i).50"]
            for (j,x) in [CGFloat(50),252,392].enumerated() { text(fields[j],x,y-24) }
        }
        for x in [35,237,377,475] {line(CGPoint(x:x,y:455),CGPoint(x:x,y:113))}
        try NSBitmapImageRep(cgImage:ctx.makeImage()!).representation(using:.png,properties:[:])!.write(to:url)
    }
    @MainActor static func run() async throws {
        guard #available(macOS 26,*) else { print("SKIP  table detection requires macOS 26"); return }
        let f = try TestFiles()
        defer {f.clean()}
        let path = f("带网格线的图片.png")
        try sample(path)
        let page = try PDFEngine.load(path)[0]
        let lines = try await TableVision.read(page)
        try expect(lines.count == 9 && lines[0] == ["物料名称","数量","单价"],"识别九行三列，排除表外标题 \(lines.prefix(2))")
        try expect(lines[3].count == 3 && lines[3][1].isEmpty && lines[3][2] == "15.50" && lines[1][1] == "424","保留空单元格与金额 \(lines[3])")
        let desk = Desk()
        defer {desk.cleanup()}
        desk.load([path],as:.xlsx)
        try await BatchTests.wait(desk)
        desk.options.worksheets.tablesOnly = true
        desk.options.numericCells = true
        desk.proofread()
        try await BatchTests.wait(desk)
        guard let proof = desk.proof else { throw DeskError(desk.error ?? "表格校对失败") }
        try expect(proof.tablesOnly && !proof.recognized.contains("Inventory") && proof.recognized.contains("\t\t15.50"),"校对表格范围")
        desk.setCorrection(proof.recognized.replacingOccurrences(of:"15.50",with:"18.75"),id:proof.id,tablesOnly:true)
        desk.proof = nil
        desk.quickSave()
        try await BatchTests.wait(desk)
        guard let result = desk.result else {throw DeskError(desk.error ?? "表格导出失败")}
        let sheet = try officePart(result,"xl/worksheets/sheet1.xml")
        try expect(sheet.contains("<v>18.75</v>") && !sheet.contains("Inventory") && !sheet.contains("r=\"B4\""),"仅导出表格且采用校对值")
        try expect(desk.pages[0].correction == nil,"表格校对不影响其他工具中的正文")
        desk.rotate(proof.id)
        try expect(desk.pages[0].tableCorrection == nil,"旋转使过期的校对失效")
        desk.undo()
        try expect(desk.pages[0].tableCorrection != nil,"撤销后找回表格校对")
        let blank = try f.pdf("无表格.pdf") { _,_ in }
        desk.load([blank])
        try await BatchTests.wait(desk)
        desk.quickSave()
        try await BatchTests.wait(desk)
        try expect(desk.error?.contains("表格") == true && desk.result == nil && desk.recent.count == 1,"不能静默漏掉无表页或发布部分结果")
        print("OK  on-device Chinese table extraction, empty cells, proofread amount, rotation, no-table rejection")
    }
}
