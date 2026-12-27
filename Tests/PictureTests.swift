import AppKit
import ImageIO
import UniformTypeIdentifiers

enum PictureTests {
    static func sample(_ url: URL) throws -> Sheet {
        let ctx = CGContext(data:nil,width:900,height:540,bitsPerComponent:8,bytesPerRow:0,
                            space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.clear(CGRect(x:0,y:0,width:900,height:540))
        for i in 0..<2000 {
            let rgb = (CGFloat(i*43%127)/127,CGFloat(i*77%269)/269,CGFloat(i*7%31)/31)
            ctx.setFillColor(CGColor(red:rgb.0,green:rgb.1,blue:rgb.2,alpha:1))
            ctx.fillEllipse(in:CGRect(x:80+i*155%710,y:45+i*79%418,width:30,height:30))
        }
        ctx.setFillColor(CGColor(red:0.87,green:0.12,blue:0.21,alpha:1))
        ctx.fill(CGRect(x:390,y:230,width:120,height:80))
        let dest = CGImageDestinationCreateWithURL(url as CFURL,UTType.png.identifier as CFString,1,nil)!
        let props: [CFString:Any] = [kCGImagePropertyPNGDictionary:[kCGImagePropertyPNGAuthor:"SAMPLE-ORIGINAL-USER"]]
        CGImageDestinationAddImage(dest,ctx.makeImage()!,props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw DeskError("图片样本写入失败") }
        return Sheet(source:url)
    }
    static func run() throws {
        let f = try TestFiles()
        defer { f.clean() }
        let page = try sample(f("彩色.png"))
        let bytes = try Data(contentsOf: page.source)
        let original = NSBitmapImageRep(data:bytes)!.colorAt(x:450,y:270)!.usingColorSpace(.sRGB)!
        var opts = ExportOptions()
        opts.photo.width = 600
        opts.photo.dpi = 300
        func write(_ page: Sheet, _ name: String) throws -> URL {
            let job = ExportJob(pages: [page], tool: .resize, options: opts, originals: [:])
            return try job.execute(to:f(name + "." + job.suffix)) { _,_ in }
        }
        for format in PhotoCodec.allCases {
            opts.photo.codec = format
            let url = try write(page, "导出")
            let source = CGImageSourceCreateWithURL(url as CFURL,nil)!
            try expect(CGImageSourceGetType(source) as String? == format.type.identifier, "实际编码与所选格式不符 \(format)")
            let image = CGImageSourceCreateImageAtIndex(source,0,nil)!
            let attrs = CGImageSourceCopyPropertiesAtIndex(source,0,nil) as! [CFString:Any]
            let info = NSBitmapImageRep(cgImage:image)
            let edge = info.colorAt(x:2,y:2)!.usingColorSpace(.sRGB)!
            let mid = info.colorAt(x:300,y:180)!.usingColorSpace(.sRGB)!
            try expect(image.width == 600 && image.height == 360,"图片比例发生变化")
            let change = max(abs(mid.redComponent - original.redComponent), abs(mid.greenComponent - original.greenComponent),
                             abs(mid.blueComponent - original.blueComponent))
            try expect(change < (format.alpha ? 0.012 : 0.045), "sRGB 下主体颜色变化过大 \(format) \(change)")
            try expect(format.alpha ? edge.alphaComponent < 0.02 : edge.redComponent > 0.92,"透明通道或白色底色 \(format)")
            try expect(!String(describing:attrs).contains("SAMPLE-ORIGINAL-USER"),"导出不应泄漏原图署名")
            if format == .jpg || format == .png {
                let dpi = (attrs[kCGImagePropertyDPIWidth] as? NSNumber)?.doubleValue ?? 0
                try expect(abs(dpi - 300) < 1,"分辨率未写入 \(format) \(dpi)")
            }
        }
        print("OK  four image codecs, DPI, transparency, sane colour and clean metadata")
        opts.photo.codec = .jpg
        opts.photo.width = 2800
        let jpg = try write(page,"不放大")
        try expect(NSBitmapImageRep(data:try Data(contentsOf:jpg))?.pixelsWide == 900,"长边上限不应放大")
        opts.photo.limitKB = 22
        let small = try write(page,"压缩")
        try expect(ExportJob.bytes(small) <= 22_000 && NSBitmapImageRep(data:try Data(contentsOf:small)) != nil,"体积未降至指定上限")
        opts.photo.limitKB = 0
        opts.photo.mode = .cover
        opts.photo.width = 295
        opts.photo.height = 413
        let id = try write(page,"定尺寸")
        let bitmap = NSBitmapImageRep(data:try Data(contentsOf:id))!
        try expect(bitmap.pixelsWide == 295 && bitmap.pixelsHigh == 413, "固定尺寸不正确")
        opts.photo.mode = .pad
        let padded = NSBitmapImageRep(data:try Data(contentsOf:write(page,"留白")))!
        try expect(padded.pixelsHigh == 413 && padded.colorAt(x:150,y:35)!.usingColorSpace(.sRGB)!.redComponent > 0.97,"画布模式留白")
        opts.photo.mode = .limit
        opts.photo.width = 740
        var rotated = page
        rotated.rotateClockwise()
        let job = ExportJob(pages:[page,rotated],tool:.resize,options:opts,originals:[:])
        let folder = try job.execute(to:f.root) { _,_ in }
        let sizes = try FileManager.default.contentsOfDirectory(at:folder,includingPropertiesForKeys:nil).map {
            NSBitmapImageRep(data:try Data(contentsOf:$0))!.pixelsWide
        }.sorted()
        try expect(sizes == [444,740], "批量旋转和分文件输出 \(sizes)")
        try expect(try Data(contentsOf:page.source) == bytes, "保留原图")
        print("OK  target KB, no unwanted upscaling, exact crop or padding, orientation and batch")
    }
}
