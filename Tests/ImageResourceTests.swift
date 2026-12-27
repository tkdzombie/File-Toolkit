import AppKit
import PDFKit

enum ImageResourceTests {
    static func make(_ url:URL) throws {
        func stream(_ dict:String,_ body:String) -> String {
            "<< \(dict) /Length \(body.utf8.count) >>\nstream\n\(body)\nendstream"
        }
        let small = "/Type /XObject /Subtype /Image /ColorSpace /DeviceRGB /Width 3 /Height 2 /BitsPerComponent 8 /Filter /ASCIIHexDecode"
        let inner = "/Type /XObject /Subtype /Form /BBox [0 0 1 1] /Resources"
        let objects = [
            "<< /Type /Catalog /Pages 2 0 R >>",
            "<< /Type /Pages /Kids [3 0 R 4 0 R] /Count 2 /Resources << /XObject << /Pg1 5 0 R /Other 6 0 R >> >> >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 320 180] /Contents 7 0 R >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 320 180] /Contents 8 0 R >>",
            stream(inner+" << /XObject << /Layer 9 0 R >> >>","q /Layer Do Q"),
            stream(small,"00FF0000FF0000FF0000FF0000FF0000FF00>"),
            stream("","q 320 0 0 180 0 0 cm /Pg1 Do /Pg1 Do Q"),
            stream("","q 320 0 0 180 0 0 cm /Other Do Q"),
            stream(inner+" << /XObject << /Img 10 0 R >> >>","q /Img Do Q"),
            stream(small+" /SMask 11 0 R","FF0000FF0000FF00000000FF0000FF0000FF>"),
            stream("/Type /XObject /Subtype /Image /ColorSpace /DeviceGray /Width 3 /Height 2 /BitsPerComponent 8 /Filter /ASCIIHexDecode","0080FFFFFFFF>")
        ]
        try FormTests.writePDF(objects,to:url)
    }
    static func run() throws {
        let f = try TestFiles()
        defer { f.clean() }
        let file = f("两层嵌套.pdf")
        try make(file)
        let pages = try PDFEngine.load(file)
        func extract(_ selection:[Sheet]) throws -> [NSBitmapImageRep] {
            let job = ExportJob(pages:selection,tool:.extract,options:.init(),originals:[:])
            let folder = try job.execute(to:f.root) { _,_ in }
            return try FileManager.default.contentsOfDirectory(at:folder,includingPropertiesForKeys:nil)
                .sorted { $0.lastPathComponent < $1.lastPathComponent }
                .compactMap { NSBitmapImageRep(data:try Data(contentsOf:$0)) }
        }
        let first = try extract([pages[0]])
        try expect(first.count == 1 && first[0].pixelsWide == 3 && first[0].pixelsHigh == 2,"共享资源中只取当前页实际绘制的嵌套图片，重复绘制只导出一次")
        let bitmap = first[0]
        let middle = bitmap.colorAt(x:1,y:0)!.usingColorSpace(.deviceRGB)!
        let bottom = bitmap.colorAt(x:0,y:1)!.usingColorSpace(.deviceRGB)!
        try expect(bitmap.colorAt(x:0,y:0)!.alphaComponent < 0.01 && abs(middle.alphaComponent-0.502) < 0.02 &&
                   middle.redComponent > 0.9 && bottom.blueComponent > 0.9 && bottom.alphaComponent > 0.98,"保留灰度软蒙版及图像朝向")
        let both = try extract([pages[1], pages[0], pages[1].duplicate()])
        try expect(both.count == 2 && both[0].colorAt(x:0,y:0)!.usingColorSpace(.deviceRGB)!.greenComponent > 0.9,"提取顺序遵循页码并去重")
        var trimmed = pages[0]
        trimmed.crop.size.width = 0.9
        try reject("拒绝从裁剪后页面提取原图") { _ = try extract([trimmed]) }
        let logo = try PictureTests.sample(f("半透明图片.png"))
        let origin = try f.pdf("真实透明.pdf") { ctx, _ in
            let rgb = CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithURL(logo.source as CFURL,nil)!,0,nil)!
            ctx.draw(rgb,in:CGRect(x:0,y:0,width:350,height:210))
        }
        let png = try extract(PDFEngine.load(origin))
        try expect(png.count == 1 && png[0].pixelsWide == 900 && png[0].colorAt(x:2,y:2)!.alphaComponent < 0.02 &&
                   png[0].colorAt(x:450,y:270)!.alphaComponent > 0.98,"系统 PDF 写入的透明图")
        print("OK  used resources only, nested forms, native soft masks, alpha pixels, page order and duplicates")
    }
}
