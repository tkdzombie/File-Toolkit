import AppKit
import CoreImage
import Vision

enum CodeKind: String, CaseIterable {
    case qr = "二维码", linear = "Code 128"
}

enum CodeEngine {
    struct Token: Identifiable {
        let id = UUID()
        let kind: String
        let value: String
        let box: CGRect
    }
    struct Generated {
        let png: Data
        let ratio: CGFloat
    }
    private static let context = CIContext(options:[.cacheIntermediates:false])
    private static func detect(_ cg: CGImage) throws -> [Token] {
        try Task.checkCancellation()
        let request = VNDetectBarcodesRequest()
        try VNImageRequestHandler(cgImage:cg).perform([request])
        try Task.checkCancellation()
        let items:[Token] = (request.results ?? []).compactMap { code in
            guard let data = code.payloadStringValue, !data.isEmpty else { return nil }
            let type = code.symbology.rawValue.replacingOccurrences(of:"VNBarcodeSymbology",with:"")
            let b = code.boundingBox
            return Token(kind:type,value:data,box:CGRect(x:b.minX,y:1-b.maxY,width:b.width,height:b.height))
        }
        return items.sorted { ($0.box.midY,$0.box.midX) < ($1.box.midY,$1.box.midX) }
    }
    static func read(_ sheet:Sheet) throws -> [Token] {
        let image = try PDFEngine.preview(sheet,maxPixels:2560)
        guard let cg = image.cgImage(forProposedRect:nil,context:nil,hints:nil) else { throw DeskError("页面读取失败。") }
        return try detect(cg)
    }
    static func generate(_ value:String, as kind:CodeKind) throws -> Generated {
        guard !value.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { throw DeskError("请输入内容。") }
        let filter: CIFilter?
        if kind == .qr {
            guard value.utf8.count <= 1900 else { throw DeskError("内容过长，最多支持 1900 字节。") }
            filter = CIFilter(name:"CIQRCodeGenerator",parameters:["inputMessage":Data(value.utf8),"inputCorrectionLevel":"M"])
        } else {
            guard value.utf8.count <= 90 && value.utf8.allSatisfy({ (32...126).contains($0) }) else {
                throw DeskError("使用英文、数字或半角符号，最多 90 个字符。")
            }
            filter = CIFilter(name:"CICode128BarcodeGenerator",parameters:[
                "inputMessage":Data(value.utf8),"inputQuietSpace":12,"inputBarcodeHeight":56
            ])
        }
        try Task.checkCancellation()
        guard let base = filter?.outputImage, base.extent.width > 1, base.extent.height > 1,
              let source = context.createCGImage(base,from:base.extent) else {
            throw DeskError("无法生成，请缩短内容后重试。")
        }
        // Whole-pixel modules and a white quiet zone survive an office print.
        let unit = max(2,min(32,1600 / (source.width+8)))
        let margin = unit*4
        let w = source.width*unit + 2*margin, h = source.height*unit + 2*margin
        guard let ctx = CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:0,
                                  space:CGColorSpaceCreateDeviceGray(),bitmapInfo:0) else { throw DeskError("无法分配图像空间。") }
        ctx.setFillColor(gray:1,alpha:1)
        ctx.fill(CGRect(x:0,y:0,width:w,height:h))
        ctx.interpolationQuality = .none
        ctx.draw(source,in:CGRect(x:margin,y:margin,width:w-2*margin,height:h-2*margin))
        guard let image = ctx.makeImage(), let png = NSBitmapImageRep(cgImage:image).representation(using:.png,properties:[:]) else {
            throw DeskError("图像编码失败。")
        }
        guard try detect(image).contains(where:{ $0.value == value }) else { throw DeskError("本机无法回读，建议缩短内容。") }
        return Generated(png:png,ratio:CGFloat(w)/CGFloat(h))
    }
}
