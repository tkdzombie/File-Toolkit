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
        let pdf = f("材料.pdf")
        Samples.materials(pdf)
        var area = try PDFEngine.load(pdf)[0]
        area.crop = CGRect(x:30.0/558,y:162.0/744,width:498.0/558,height:273.0/744)
        let expected = [["材料名称","数量","单位"],["文件夹","102","个"],["牛皮纸袋","105","只"],
                        ["标签纸","108","张"],["资料盒","111","个"]]
        let entries = try await TableVision.read(area)
        try expect(entries == expected,"框选的 PDF 表格应逐格保留原文字和单位，不混入编号 \(entries)")
        let check = Desk()
        defer { check.cleanup() }
        check.load([pdf],as:.organize)
        try await BatchTests.wait(check)
        check.toggleArea()
        check.area = area.crop
        check.recognizeArea(table:true)
        try await BatchTests.wait(check)
        guard let extracted = check.proof else { throw DeskError(check.error ?? "无法提取表格") }
        try expect(TextEngine.correctedRows(extracted.recognized) == expected,"校对视图保留全部单位")
        check.saveAreaProof(extracted,value:extracted.recognized)
        try await BatchTests.wait(check)
        guard let saved = check.result else { throw DeskError(check.areaIssue ?? "导出工作簿失败") }
        let cells = try officePart(saved,"xl/worksheets/sheet1.xml")
        try expect(cells.contains("r=\"C2\"") && cells.contains("r=\"C5\"") && cells.components(separatedBy:">个<").count==3 &&
                   !cells.contains("PRIVATE"),"两处单字和表格边界 \(cells.prefix(200))")
        var settings = ExportOptions()
        settings.worksheets.tablesOnly = true
        let batch = ExportJob(pages:[area],tool:.xlsx,options:settings,originals:[:])
        let ready = try await batch.preparingTables { _,_ in }
        try expect(ready.tableRows[area.id] == expected,"直接导出与校对视图结果一致")
        print("OK  selected PDF table recovers both single-character unit cells")
        try visibility(f)
        var photoOptions = ExportOptions()
        photoOptions.format = .png
        photoOptions.pixels = 3600
        let photo = try ExportJob(pages:[area],tool:.raster,options:photoOptions,originals:[:])
            .execute(to:f("图片表格.png")) { _,_ in }
        let picture = try await TableVision.read(Sheet(source:photo))
        try expect(picture == expected,"只有像素的表格也应保留数字旁的单位 \(picture)")
        let forced = try await TableVision.read(area,forceOCR:true)
        try expect(forced == expected,"强制 OCR 不使用原文字层 \(forced)")
        try unitBlanks(area)
        print("OK  photo-only and forced OCR tables with single-character units")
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
    static func unitBlanks(_ area:Sheet) throws {
        // The first unit is actually blank, the second obscured, the third
        // already approved, and the fourth has a non-matching OCR quantity.
        let base = try PDFEngine.raster(area,size:CGSize(width:2048,height:1122),fill:false,alpha:false)
        let ctx = CGContext(data:nil,width:2048,height:1122,bitsPerComponent:8,bytesPerRow:0,
                            space:CGColorSpaceCreateDeviceGray(),bitmapInfo:CGImageAlphaInfo.none.rawValue)!
        ctx.draw(base,in:CGRect(x:0,y:0,width:2048,height:1122))
        ctx.setFillColor(CGColor(gray:1,alpha:1))
        ctx.fill(CGRect(x:1480,y:690,width:280,height:170))
        ctx.setFillColor(CGColor(gray:0,alpha:1))
        ctx.fill(CGRect(x:1510,y:495,width:196,height:124))
        let rows = [["名称","数量","单位"],["甲","102",""],["乙","105",""],["丙","108","已核对"],["丁","333",""]]
        var bounds = [TableText.Cell]()
        for n in 0..<4 {
            let y = 0.198+0.195*CGFloat(n)
            bounds.append(TableText.Cell(row:n+1,column:1,box:CGRect(x:0.326,y:y,width:0.338,height:0.195)))
            bounds.append(TableText.Cell(row:n+1,column:2,box:CGRect(x:0.664,y:y,width:0.319,height:0.195)))
        }
        let read = try UnitOCR.read(rows,in:bounds,image:ctx.makeImage()!)
        try expect(read == rows,"不能猜测空单位或覆盖已校对的文字 \(read)")
    }
    static func visibility(_ f:TestFiles) throws {
        let paper = try f.pdf("局部遮挡.pdf",size:CGSize(width:500,height:440)) { ctx,_ in
            func line(_ s:String,at x:Int,_ y:Int) {
                ctx.textPosition = CGPoint(x:x,y:y)
                ctx.setFillColor(CGColor(gray:0,alpha:1))
                CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string:s,attributes:[.font:NSFont(name:"Helvetica",size:24)!])),ctx)
            }
            line("017.50",at:40,361)
            line("8007",at:40,246)
            line("Hidden",at:40,139)
            line("HidePart",at:40,34)
            ctx.setFillColor(CGColor(gray:1,alpha:1))
            ctx.fill(CGRect(x:0,y:120,width:250,height:70))
            ctx.setFillColor(CGColor(gray:0,alpha:1))
            ctx.fill(CGRect(x:0,y:222,width:250,height:58))
            ctx.fill(CGRect(x:90,y:10,width:160,height:55))
        }
        var page = try PDFEngine.load(paper)[0]
        guard let labels = try TableText(page) else { throw DeskError("无 PDF 原文字") }
        let boxes = (0..<4).map {
            TableText.Cell(row:$0,column:0,box:CGRect(x:0,y:0.25*CGFloat($0),width:0.5,height:0.25))
        }
        let cells = try labels.reconcile([["O17.50"],[""],[""],[""]],in:boxes)
        try expect(cells == [["017.50"],[""],[""],[""]],"修正数字但不提取白底覆盖、黑块和部分被挡的文字 \(cells)")
        page.notes = [PageNote(kind:.cover,box:Sheet.full)]
        try expect(try TableText(page) == nil,"带遮盖页面完全跳过原文核对")
        print("OK  native number correction with fully white, black, partially covered and app-marked cells left blank")
    }
}
