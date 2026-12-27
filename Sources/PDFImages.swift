import AppKit
import ImageIO
import UniformTypeIdentifiers

/// Read only ordinary image XObjects. Unsupported masks, unusual color models,
/// and custom decode arrays stay untouched during compression.
enum PDFImages {
    /// A large bitmap alongside a few native words is commonly a scan with a
    /// machine-generated header or page number. Inspect dimensions only.
    static func hasScan(_ page: CGPDFPage?) -> Bool {
        guard let page, let resources = page.getDictionary("Resources") else { return false }
        var objects:CGPDFDictionaryRef?
        guard CGPDFDictionaryGetDictionary(resources,"XObject",&objects) else { return false }
        return withExtendedLifetime(page) {
            guard let used = try? PDFResourceReader().images(on:page) else { return false }
            return used.contains { stream in
                var width = 0, height = 0
                guard let data = CGPDFStreamGetDictionary(stream),
                      CGPDFDictionaryGetInteger(data,"Width",&width),
                      CGPDFDictionaryGetInteger(data,"Height",&height) else { return false }
                return min(width,height) >= 350 && max(width,height) >= 600
            }
        }
    }

    struct Index: Decodable {
        let pages: [Page]
        struct Page: Decodable {
            let images: [Item]
            let pageposfrom1: Int
        }
        struct Item: Decodable {
            let path: [String]
            let object: String
            let width: Int?
            let height: Int?
        }
    }
    struct Picture {
        let cg: CGImage
        let byteCount: Int
        let gray: Bool
    }

    static func index(_ url: URL, in scratch: Scratch) throws -> Index {
        let file = scratch.url("pages.json")
        try LocalPDF.run(["images", url.path], output: file, helper:.composer)
        guard ExportJob.bytes(file) < 96_000_000 else { throw DeskError("PDF 中的图片过多，请分段处理。") }
        return try JSONDecoder().decode(Index.self, from: Data(contentsOf: file, options: .mappedIfSafe))
    }

    private static func space(_ dict: CGPDFDictionaryRef) -> CGColorSpace? {
        var name: UnsafePointer<CChar>?
        if CGPDFDictionaryGetName(dict, "ColorSpace", &name), let name {
            switch String(cString: name) {
            case "DeviceRGB": return CGColorSpaceCreateDeviceRGB()
            case "DeviceGray": return CGColorSpaceCreateDeviceGray()
            default: return nil
            }
        }
        var array: CGPDFArrayRef?
        var format = CGPDFDataFormat.raw
        var profile: CGPDFStreamRef?
        guard CGPDFDictionaryGetArray(dict, "ColorSpace", &array), let array,
              CGPDFArrayGetCount(array) >= 2, CGPDFArrayGetName(array, 0, &name), let name,
              String(cString: name) == "ICCBased",
              CGPDFArrayGetStream(array, 1, &profile), let profile,
              let contents = CGPDFStreamCopyData(profile, &format), format == .raw,
              let space = CGColorSpace(iccData: contents), space.model == .rgb || space.model == .monochrome
        else { return nil }
        return space
    }

    static func picture(_ item: Index.Item, on page: CGPDFPage) -> Picture? {
        guard let width = item.width, let height = item.height,
              width > 0, height > 0, width < 50_000, height < 50_000, width * height <= 58_000_000,
              (1...21).contains(item.path.count), var resources = page.getDictionary("Resources") else { return nil }
        for (i,name) in item.path.enumerated() {
            var objects: CGPDFDictionaryRef?
            var stream: CGPDFStreamRef?
            var type: UnsafePointer<CChar>?
            guard name.hasPrefix("/"), !name.contains("\0"),
                  CGPDFDictionaryGetDictionary(resources, "XObject", &objects), let objects,
                  CGPDFDictionaryGetStream(objects, String(name.dropFirst()), &stream), let stream,
                  let dict = CGPDFStreamGetDictionary(stream),
                  CGPDFDictionaryGetName(dict,"Subtype",&type), let type else { return nil }
            if i + 1 == item.path.count {
                guard String(cString:type) == "Image" else { return nil }
                return decode(stream,dict:dict,width:width,height:height,extracting:false)
            }
            var next: CGPDFDictionaryRef?
            guard String(cString:type) == "Form", CGPDFDictionaryGetDictionary(dict,"Resources",&next),
                  let next else { return nil }
            resources = next
        }
        return nil
    }
    private static func decode(_ stream:CGPDFStreamRef, dict:CGPDFDictionaryRef, width:Int,height:Int,extracting:Bool) -> Picture? {
        var bits = 0, w = 0, h = 0, length = 0
        guard width > 0, height > 0, width < 50_000, height < 50_000, width * height <= 58_000_000 else { return nil }
        guard CGPDFDictionaryGetInteger(dict, "Width", &w), w == width,
              CGPDFDictionaryGetInteger(dict, "Height", &h), h == height,
              CGPDFDictionaryGetInteger(dict, "BitsPerComponent", &bits), bits == 8,
              CGPDFDictionaryGetInteger(dict, "Length", &length), length > 0 else { return nil }
        var any: CGPDFObjectRef?
        let skip = ["Mask","ImageMask","Alternates","OC","Matte"] +
            (extracting ? [] : ["SMask", "Decode", "StructParent", "Metadata"])
        for key in skip {
            if CGPDFDictionaryGetObject(dict, key, &any) { return nil }
        }
        guard let color = space(dict) else { return nil }
        if extracting, CGPDFDictionaryGetObject(dict,"Decode",&any) {
            var table:CGPDFArrayRef?
            guard CGPDFDictionaryGetArray(dict,"Decode",&table),let table,
                  CGPDFArrayGetCount(table) == color.numberOfComponents * 2 else { return nil }
            for i in 0..<CGPDFArrayGetCount(table) {
                var value:CGPDFReal = 0
                guard CGPDFArrayGetNumber(table,i,&value), value == CGFloat(i%2) else { return nil }
            }
        }
        let gray = color.model == .monochrome
        var format = CGPDFDataFormat.raw
        guard let data = CGPDFStreamCopyData(stream, &format) else { return nil }
        if format != .raw {
            guard let source = CGImageSourceCreateWithData(data, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
                  image.width == width, image.height == height else { return nil }
            return Picture(cg: image, byteCount: length, gray: gray)
        }
        let stride = width * color.numberOfComponents
        guard format == .raw, CFDataGetLength(data) == stride * height, let provider = CGDataProvider(data: data),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: color.numberOfComponents * 8,
                                  bytesPerRow: stride, space: color, bitmapInfo: CGBitmapInfo(rawValue: 0),
                                  provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else { return nil }
        return Picture(cg: image, byteCount: length, gray: gray)
    }

    static func embedded(_ key:String,in url:URL) -> CGImage? {
        guard key.hasPrefix("/"), !key.contains("\0"), let document = CGPDFDocument(url as CFURL),
              document.numberOfPages == 1, !document.isEncrypted, let page = document.page(at:1),
              let resources = page.getDictionary("Resources") else { return nil }
        defer { withExtendedLifetime((document,page)) {} }
        var objects:CGPDFDictionaryRef?, stream:CGPDFStreamRef?, type:UnsafePointer<CChar>?
        guard CGPDFDictionaryGetDictionary(resources,"XObject",&objects), let objects,
              CGPDFDictionaryGetStream(objects,String(key.dropFirst()),&stream), let stream,
              let dict = CGPDFStreamGetDictionary(stream), CGPDFDictionaryGetName(dict,"Subtype",&type),
              let type, String(cString:type) == "Image" else { return nil }
        return extracted(stream)
    }

    private static func extracted(_ stream:CGPDFStreamRef) -> CGImage? {
        var width = 0, height = 0
        guard let dict = CGPDFStreamGetDictionary(stream),
              CGPDFDictionaryGetInteger(dict,"Width",&width), CGPDFDictionaryGetInteger(dict,"Height",&height),
              let art = decode(stream,dict:dict,width:width,height:height,extracting:true) else { return nil }
        var obj:CGPDFObjectRef?, soft:CGPDFStreamRef?
        guard CGPDFDictionaryGetObject(dict,"SMask",&obj) else { return art.cg }
        guard CGPDFDictionaryGetStream(dict,"SMask",&soft), let soft, let mask = CGPDFStreamGetDictionary(soft),
              !CGPDFDictionaryGetObject(mask,"SMask",&obj),
              let opacity = decode(soft,dict:mask,width:width,height:height,extracting:true), opacity.gray,
              let combined = art.cg.masking(opacity.cg),
              let ctx = CGContext(data:nil,width:width,height:height,bitsPerComponent:8,bytesPerRow:0,
                                  space:CGColorSpace(name:CGColorSpace.sRGB)!,
                                  bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let box = CGRect(x:0,y:0,width:width,height:height)
        ctx.clear(box)
        ctx.draw(combined,in:box)
        return ctx.makeImage()
    }

    private struct Recipe {
        let edge: Double
        let quality: Double
        init(_ edge:Double,_ quality:Double) { self.edge = edge; self.quality = quality }
    }
    private static let settings = [Recipe(2600,0.88),Recipe(1750,0.72),Recipe(1150,0.50)]
    private static let shrink = [
        Recipe(3900,0.94),Recipe(3200,0.91),settings[0],Recipe(2150,0.82),settings[1],
        Recipe(1450,0.63),settings[2],Recipe(940,0.44),Recipe(760,0.34),Recipe(600,0.26),Recipe(450,0.22)
    ]
    private static let lossless = ["--object-streams=generate","--recompress-flate","--compression-level=9"]
    static func optimize(_ url: URL, to target: URL, level: Int, limitKB: Int, imageEdge:Int? = nil) throws {
        if level == -1 { return try LocalPDF.run(lossless + [url.path,target.path]) }
        let scratch = try Scratch()
        defer { scratch.clean() }
        let manager = FileManager.default
        let limit = level == 3 ? Int64(limitKB) * 1000 : 0
        if level == 3 && ExportJob.bytes(url) <= limit { return try manager.copyItem(at:url,to:target) }
        guard let doc = CGPDFDocument(url as CFURL) else { throw DeskError("无法打开 PDF。") }
        let pages = try index(url, in: scratch).pages
        guard pages.count == doc.numberOfPages else { throw DeskError("无法验证 PDF 页数。") }
        if settings.indices.contains(level) {
            let recipe = imageEdge.map { Recipe(Double($0),settings[level].quality) } ?? settings[level]
            return try rewrite(url,to:target,document:doc,pages:pages,recipe:recipe)
        }
        guard level == 3 else { throw DeskError("未知压缩模式。") }
        let first = scratch.url("lossless.pdf")
        try LocalPDF.run(lossless + [url.path,first.path])
        var smallest = ExportJob.bytes(first)
        if smallest > 0 && smallest <= limit { return try manager.moveItem(at:first,to:target) }
        // Every probe is generated directly from the original streams. Repeated
        // JPEG transcodes accumulate damage and make the byte target unreliable.
        var lower = 0, upper = shrink.count - 1
        var winner: URL?
        let hasImages = pages.contains { !$0.images.isEmpty }
        while hasImages && lower <= upper {
            try Task.checkCancellation()
            let i = (lower + upper) / 2
            let trial = scratch.url("trial-\(i).pdf")
            try rewrite(url,to:trial,document:doc,pages:pages,recipe:shrink[i])
            let size = ExportJob.bytes(trial)
            guard size > 0 else { throw DeskError("压缩文件为空。") }
            smallest = min(smallest,size)
            if size <= limit {
                if let winner { try? manager.removeItem(at:winner) }
                winner = trial
                upper = i - 1
            } else {
                try manager.removeItem(at:trial)
                lower = i + 1
            }
        }
        guard let winner else {
            throw DeskError("保留文字时最小测得 \((smallest+999)/1000) KB。请提高上限或拆分导出。")
        }
        try manager.moveItem(at:winner,to:target)
    }

    private static func rewrite(_ url: URL, to target:URL, document doc:CGPDFDocument, pages:[Index.Page], recipe:Recipe) throws {
        let scratch = try Scratch()
        defer { scratch.clean() }
        var patches = [String: Any]()
        var handled = Set<String>()
        for page in pages {
            try Task.checkCancellation()
            guard let source = doc.page(at: page.pageposfrom1) else { continue }
            for item in page.images where handled.insert(item.object).inserted {
                try Task.checkCancellation()
                try autoreleasepool {
                    guard max(item.width ?? 0, item.height ?? 0) >= 200,
                          let image = picture(item, on: source),
                          let compressed = encode(image, recipe:recipe), compressed.data.count < image.byteCount else { return }
                    let output = scratch.url("image-\(patches.count).jpg")
                    try compressed.data.write(to: output)
                    let dict: [String: Any] = [
                        "/Type": "/XObject", "/Subtype": "/Image", "/Filter": "/DCTDecode",
                        "/Width": compressed.width, "/Height": compressed.height,
                        "/ColorSpace": image.gray ? "/DeviceGray" : "/DeviceRGB",
                        "/BitsPerComponent": 8, "/Interpolate": true
                    ]
                    patches["obj:" + item.object] = ["stream": ["dict": dict, "datafile": output.path] as [String: Any]]
                }
            }
        }
        var args = lossless
        if !patches.isEmpty {
            let json = scratch.url("patch.json")
            let update: [String: Any] = ["qpdf": [["jsonversion": 2], patches] as [Any]]
            try JSONSerialization.data(withJSONObject: update).write(to: json)
            args.append("--update-from-json=" + json.path)
        }
        try LocalPDF.run(args + [url.path, target.path])
    }

    private static func encode(_ image: Picture, recipe: Recipe) -> (data: Data, width: Int, height: Int)? {
        let source = image.cg
        let scale = min(1.0, recipe.edge / Double(max(source.width, source.height)))
        let w = max(1, Int((Double(source.width) * scale).rounded()))
        let h = max(1, Int((Double(source.height) * scale).rounded()))
        let color = image.gray ? CGColorSpaceCreateDeviceGray() : CGColorSpace(name: CGColorSpace.sRGB)!
        let alpha: CGImageAlphaInfo = image.gray ? .none : .noneSkipLast
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: color, bitmapInfo: alpha.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(source, in: CGRect(x: 0, y: 0, width: w, height: h))
        let data = NSMutableData()
        guard let cg = ctx.makeImage(),
              let out = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(out, cg, [kCGImageDestinationLossyCompressionQuality: recipe.quality] as CFDictionary)
        guard CGImageDestinationFinalize(out) else { return nil }
        return (data as Data, w, h)
    }
}

extension CGPDFPage {
    func getDictionary(_ name: String) -> CGPDFDictionaryRef? {
        var node = dictionary
        for _ in 0..<64 {
            guard let current = node else { return nil }
            var value: CGPDFDictionaryRef?
            if CGPDFDictionaryGetDictionary(current, name, &value) { return value }
            if !CGPDFDictionaryGetDictionary(current, "Parent", &node) { return nil }
        }
        return nil
    }
}

extension PDFImages {
    static func extract(_ pages: [Sheet], to folder: URL, progress: (Int, Int) -> Void) throws {
        guard pages.allSatisfy({ $0.source.pathExtension.lowercased() == "pdf" && !$0.hasCrop && $0.notes.isEmpty }) else {
            throw DeskError("提取内嵌图片需要未裁剪的 PDF。只要可见区域，请用“转图片”。")
        }
        let reader = try PDFResourceReader()
        var cache = [URL:CGPDFDocument]()
        var seen = [URL:[Int:URL]]()
        var count = 0
        for (position,page) in pages.enumerated() {
            try Task.checkCancellation()
            progress(position+1,pages.count)
            guard let pdf = cache[page.source] ?? CGPDFDocument(page.source as CFURL),
                  pdf.allowsCopying, pdf.isUnlocked else {
                throw DeskError("无法读取 PDF 图片，请检查文档权限。")
            }
            if cache.count >= 12 && cache[page.source] == nil { cache.removeAll() }
            cache[page.source] = pdf
            guard page.index >= 0 && page.index < pdf.numberOfPages,
                  let source = pdf.page(at:page.index+1) else { throw DeskError("无法读取所选页面。") }
            try withExtendedLifetime(pdf) {
                for stream in try reader.images(on:source) {
                    try Task.checkCancellation()
                    try autoreleasepool {
                        guard let art = extracted(stream) else { return }
                        let image = NSBitmapImageRep(cgImage:art)
                        guard let data = image.representation(using:.png,properties:[:]) else {
                            throw DeskError("无法生成 PNG。")
                        }
                        let fingerprint = data.hashValue
                        if let previous = seen[page.source]?[fingerprint],
                           try Data(contentsOf:previous,options:.mappedIfSafe) == data { return }
                        count += 1
                        let name = String(format:"%04ld-第%ld页.png",count,page.originalIndex+1)
                        let target = folder.appendingPathComponent(name)
                        try data.write(to:target,options:.atomic)
                        seen[page.source,default:[:]][fingerprint] = target
                    }
                }
            }
        }
        if count == 0 { throw DeskError("所选页面没有可提取的普通图片。可用“转图片”导出整页。") }
    }
}
