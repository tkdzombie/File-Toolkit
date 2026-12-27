import AppKit
import ImageIO
import UniformTypeIdentifiers

enum PhotoCodec: String, CaseIterable, Codable {
    case jpg = "JPG", png = "PNG", heic = "HEIC", tiff = "TIFF"
    var alpha: Bool { self == .png || self == .tiff }
    var type: UTType {
        switch self {
        case .jpg: return .jpeg
        case .png: return .png
        case .heic: return .heic
        case .tiff: return .tiff
        }
    }
}
enum PhotoSizing: String, CaseIterable, Codable {
    case limit = "等比缩小", cover = "居中裁剪", pad = "补边适配"
}
struct PhotoOptions: Equatable, Codable {
    var codec = PhotoCodec.jpg
    var mode = PhotoSizing.limit
    var width = 1920
    var height = 1080
    var dpi = 144
    var quality = 0.86
    var limitKB = 0
    var valid: Bool {
        (1...12000).contains(width) && (mode == .limit || (1...12000).contains(height)) &&
            (1...2400).contains(dpi) && (0...1_000_000).contains(limitKB) && quality.isFinite
    }
    func size(for sheet: Sheet) throws -> CGSize {
        guard valid else { throw DeskError("宽高应在 1 到 12000 像素之间。") }
        if mode != .limit { return CGSize(width: width,height: height) }
        let image = try PDFEngine.dimensions(sheet)
        let scale = min(sheet.isPicture ? 1 : CGFloat.greatestFiniteMagnitude, CGFloat(width) / max(image.width,image.height))
        return CGSize(width:max(1,(image.width*scale).rounded()), height:max(1,(image.height*scale).rounded()))
    }
}

enum PhotoEngine {
    struct Result {
        let data: Data
        let size: CGSize
        func preview() throws -> NSImage {
            let args: [CFString:Any] = [kCGImageSourceThumbnailMaxPixelSize:2000,
                                        kCGImageSourceCreateThumbnailFromImageAlways:true]
            guard let input = CGImageSourceCreateWithData(data as CFData,nil),
                  let image = CGImageSourceCreateThumbnailAtIndex(input,0,args as CFDictionary)
            else { throw DeskError("无法预览输出图片。") }
            return NSImage(cgImage:image,size:CGSize(width:image.width,height:image.height))
        }
        var detail: String {
            let bytes = ByteCountFormatter.string(fromByteCount:Int64(data.count),countStyle:.file)
            return "\(Int(size.width)) × \(Int(size.height))  ·  \(bytes)"
        }
    }
    static func data(_ image: CGImage, codec: PhotoCodec, dpi: Int, quality: CGFloat) throws -> Data {
        let bytes = NSMutableData()
        let failure = DeskError("无法写入 \(codec.rawValue)，请调整尺寸或选择其他格式。")
        guard let destination = CGImageDestinationCreateWithData(bytes,codec.type.identifier as CFString,1,nil) else { throw failure }
        var properties: [CFString:Any] = [kCGImagePropertyDPIWidth:dpi,kCGImagePropertyDPIHeight:dpi]
        if !codec.alpha { properties[kCGImageDestinationLossyCompressionQuality] = min(1,max(0.02,quality)) }
        if codec == .tiff { properties[kCGImagePropertyTIFFDictionary] = [kCGImagePropertyTIFFCompression:5] }
        CGImageDestinationAddImage(destination,image,properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) && bytes.length > 0 else { throw failure }
        return bytes as Data
    }

    static func encode(_ sheet: Sheet, options: PhotoOptions) throws -> Result {
        var size = try options.size(for:sheet)
        let budget = options.codec == .jpg ? options.limitKB * 1000 : 0
        for _ in 0..<8 {
            try Task.checkCancellation()
            let image = try PDFEngine.raster(sheet,size:size,fill:options.mode == .cover,alpha:options.codec.alpha)
            func compress(_ quality: Double) throws -> Data {
                try Task.checkCancellation()
                return try autoreleasepool { try data(image,codec:options.codec,dpi:options.dpi,quality:quality) }
            }
            var upper = max(0.18, min(1, options.quality))
            let requested = try compress(upper)
            if budget == 0 || requested.count <= budget { return Result(data: requested, size:size) }
            var lower = 0.15
            var best = try compress(lower)
            if best.count <= budget {
                for _ in 0..<7 {
                    let mid = (lower+upper)/2
                    let encoded = try compress(mid)
                    if encoded.count > budget { upper = mid }
                    else { lower = mid; best = encoded }
                }
                return Result(data:best,size:size)
            }
            guard options.mode == .limit, max(size.width,size.height) > 64 else { break }
            let factor = min(0.85,sqrt(Double(budget)/Double(best.count))*0.95)
            size = CGSize(width:max(1,floor(size.width*factor)),height:max(1,floor(size.height*factor)))
        }
        throw DeskError("当前尺寸无法满足体积上限。请提高上限或选“等比缩小”。")
    }
}
