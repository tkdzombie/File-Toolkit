import AppKit
import PDFKit

enum MarkTests {
    static func run() throws {
        let f = try TestFiles()
        defer { f.clean() }
        let url = try f.pdf("三页.pdf",pages:3,size:CGSize(width:420,height:594)) { ctx,_ in
            ctx.setFillColor(CGColor(gray:0.84,alpha:1));ctx.fill(CGRect(x:30,y:60,width:360,height:480))
        }
        var options = ExportOptions()
        options.mark.numbered = true
        options.mark.prefix = "A-"
        options.mark.firstNumber = 15
        options.mark.numberStyle = .serial
        options.mark.position = .outside
        options.mark.skipCover = true
        options.mark.header = "文件日期"
        options.mark.footer = "归档"
        let pages = try PDFEngine.load(url)
        let job = ExportJob(pages:pages,tool:.mark,options:options,originals:[:])
        let result = try job.execute(to:f("页码.pdf")) { _,_ in }
        let doc = PDFDocument(url:result)!
        try expect(doc.page(at:0)!.numberOfCharacters == 0, "保留封面")
        for (i,tag) in [(1,"A-0015"),(2,"A-0016")] {
            let page = doc.page(at:i)!
            try expect(page.string?.contains("文件日期") == true && page.string?.contains("归档") == true,"页眉和页脚")
            let selections = doc.findString(tag,withOptions:[])
            try expect(selections.count == 1 && selections[0].pages[0].pageRef?.pageNumber == i+1,"连续编号 \(tag) \(page.string ?? "-")")
            let region = selections[0].bounds(for:page)
            try expect(region.midY < 42 && (i == 1 ? region.midX < 100 : region.midX > 320),"双面外侧页码 \(region)")
        }
        let mark = options.mark
        let req = RenderRequest(pages:[pages[2]],pixels:594,mark:mark,position:3,total:3)
        let preview = try req.render()
        let output = try PDFEngine.preview(Sheet(source:result,index:2),maxPixels:594)
        let a = NSBitmapImageRep(data:preview.tiffRepresentation!)!
        let b = NSBitmapImageRep(data:output.tiffRepresentation!)!
        func darkPixels(_ bitmap:NSBitmapImageRep) -> [Int] {
            var result = [Int]()
            for y in 545..<594 {
                for x in 265..<420 {
                    if bitmap.colorAt(x:x,y:y)!.usingColorSpace(.deviceRGB)!.redComponent < 0.6 { result.append(1000*y+x) }
                }
            }
            return result
        }
        let ink = darkPixels(b)
        try expect(ink.count > 18 && darkPixels(a) == ink, "预览与导出页码像素一致")
        var stamp = MarkOptions()
        stamp.numberStyle = .chinese
        stamp.numbered = true
        try expect(stamp.number(at:2,total:7) == "第 2 页 / 共 7 页", "中文样式")
        stamp.numbered = false
        stamp.mode = .image
        stamp.logo = try CodeEngine.generate("FORM-149",as:.qr).png
        stamp.opacity = 1
        stamp.angle = 0
        stamp.tiled = false
        let target = f("Logo.pdf")
        try stamp.apply(url,to:target)
        try expect(try CodeEngine.read(Sheet(source:target)).first?.value == "FORM-149", "实图水印可以识别")
        print("OK  cover skip, custom running heads, mirrored serials, footer preview pixels and image watermark")
    }
}
