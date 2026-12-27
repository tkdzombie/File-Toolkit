import AppKit
import CoreImage
import CoreText
import PDFKit

enum ScanTests {
    static func photo(_ url: URL) throws -> Sheet {
        let ctx = CGContext(data: nil, width: 940, height: 1280, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.setFillColor(CGColor(red: 0.95, green: 0.94, blue: 0.89, alpha: 1))
        ctx.fill(CGRect(x: 0,y: 0,width: 940,height: 1280))
        ctx.setFillColor(CGColor(red: 0.07, green: 0.21, blue: 0.52, alpha: 1))
        ctx.fill(CGRect(x: 0,y: 1120,width: 940,height: 160))
        for i in 0...10 {
            let text = i == 0 ? "材料清单 2026" : "Inventory list      Sample  \(510+i)"
            ctx.textPosition = CGPoint(x: 70, y: 1170-100*i)
            let font = NSFont(name: "PingFangSC-Regular",size: i == 0 ? 66 : 45)!
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: text,attributes: [
                .font:font,.foregroundColor:i == 0 ? NSColor.white : .black
            ]))
            CTLineDraw(line,ctx)
        }
        let input = CIImage(cgImage: ctx.makeImage()!)
        let sheet = input.applyingFilter("CIPerspectiveTransform",parameters:[
            "inputTopLeft":CIVector(x:200,y:1360), "inputTopRight":CIVector(x:1080,y:1250),
            "inputBottomRight":CIVector(x:1170,y:95), "inputBottomLeft":CIVector(x:90,y:160)
        ])
        let photo = sheet.composited(over: CIImage(color:CIColor(red:0.19,green:0.15,blue:0.13)))
        let image = CIContext().createCGImage(photo, from: CGRect(x:0,y:0,width:1300,height:1500))!
        try NSBitmapImageRep(cgImage:image).representation(using:.png, properties:[:])!.write(to:url)
        return Sheet(source: url)
    }
    @MainActor static func run() throws {
        let f = try TestFiles()
        defer { f.clean() }
        let page = try photo(f("扫描样张.png"))
        let frame = try ScanEngine.detect(page)
        try expect(frame.valid && frame.area > 0.50 && frame.area < 0.74 && abs(frame.points[0].x - 0.154) < 0.05,
                   "应识别纸张边界，实际 \(frame)")
        try expect(frame.moving(0, to: CGPoint(x:1,y:1)) == frame, "禁止四角交叉")
        try expect(frame.moving(0, to: CGPoint(x:-0.1,y:0)).points[0] == .zero, "越界拖动需限制在图片内")
        let desk = Desk()
        defer { desk.cleanup() }
        desk.pages = [page]; desk.selected = page.id
        desk.changeTool(.scan)
        desk.setQuad(frame, on: page.id)
        desk.rotate(page.id)
        try expect(desk.current?.quad == frame.rotated, "旋转后四点同步变化")
        desk.undo()
        try expect(desk.current?.quad == frame, "撤销旋转恢复边缘")
        desk.undo()
        try expect(desk.current?.quad == nil, "撤销自动框选")
        print("OK  detection, convex quad, clamping, rotation and undo")
        for style in ScanStyle.allCases {
            var options = ExportOptions()
            options.scan.style = style
            options.scan.searchable = style == .color
            let job = ExportJob(pages:[page],tool:.scan,options:options,originals:[:])
            let url = try job.execute(to: f(style.rawValue + ".pdf")) { _,_ in }
            let doc = PDFDocument(url:url)!
            let size = doc.page(at:0)!.bounds(for:.mediaBox).size
            try expect(abs(size.width - 595) < 1 && abs(size.height - 842) < 1, "A4 扫描件尺寸 \(size)")
            if options.scan.searchable { try expect(doc.string?.contains("Inventory") == true,"扫描件文字不可搜索 \(doc.string ?? "")") }
            let image = try ScanEngine.image(page, options: options.scan, maxPixels: 1350)
            let pixels = NSBitmapImageRep(cgImage:image)
            let top = pixels.colorAt(x:pixels.pixelsWide/2,y:pixels.pixelsHigh/40)!.usingColorSpace(.sRGB)!
            let bottom = pixels.colorAt(x:pixels.pixelsWide/2,y:pixels.pixelsHigh*94/100)!.usingColorSpace(.sRGB)!
            try expect(bottom.redComponent > 0.78 && top.redComponent < 0.50, "方向或边框有误 \(style) \(top) \(bottom)")
            if style == .mono || style == .gray { try expect(abs(top.redComponent-top.blueComponent)<0.03, "灰度模式存在彩色") }
        }
        print("OK  perspective correction, colour and monochrome effects, A4 size, OCR layer")
    }
}
