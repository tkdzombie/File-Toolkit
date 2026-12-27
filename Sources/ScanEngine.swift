import AppKit
import Vision
import CoreImage
import ImageIO
import UniformTypeIdentifiers

struct ScanQuad: Equatable {
    // Top-left, top-right, bottom-right, bottom-left. Units are fractions of the visible page.
    var points: [CGPoint]
    static let full = ScanQuad(points: [.zero, CGPoint(x:1,y:0),CGPoint(x:1,y:1),CGPoint(x:0,y:1)])
    var area: CGFloat {
        guard points.count == 4 else { return 0 }
        var twice: CGFloat = 0
        for i in 0..<4 {
            let a = points[i], b = points[(i+1)%4]
            twice += a.x*b.y - b.x*a.y
        }
        return twice * 0.5
    }
    var valid: Bool {
        guard points.count == 4, area >= 0.018 else { return false }
        for i in 0..<4 {
            let a = points[i], b = points[(i+1)%4], c = points[(i+2)%4]
            guard (0...1).contains(a.x), (0...1).contains(a.y), hypot(a.x-b.x,a.y-b.y) > 0.04,
                  (b.x-a.x)*(c.y-b.y) - (b.y-a.y)*(c.x-b.x) > 0.003 else { return false }
        }
        return true
    }
    func moving(_ index: Int, to point: CGPoint) -> Self {
        guard points.indices.contains(index), point.x.isFinite, point.y.isFinite else { return self }
        var test = self
        test.points[index] = CGPoint(x: max(0,min(point.x,1)), y: max(0,min(point.y,1)))
        return test.valid ? test : self
    }
    var rotated: Self {
        guard valid else { return .full }
        let values = [3,0,1,2].map { CGPoint(x: 1-points[$0].y, y: points[$0].x) }
        return ScanQuad(points: values)
    }
    /// The automatic contour straddles the paper/desk colour transition.
    /// Move the detected edges inward by roughly three pixels per 1000.
    var insidePaper: Self {
        guard valid, area < 0.989 else { return .full }
        let x = points.map(\.x).reduce(0,+) / 4, y = points.map(\.y).reduce(0,+) / 4
        return ScanQuad(points: points.map { CGPoint(x: $0.x*0.993 + x*0.007, y:$0.y*0.993 + y*0.007) })
    }
}

enum ScanStyle: String, CaseIterable, Codable {
    case original = "原色", color = "增强", gray = "灰度", mono = "黑白"
}
struct ScanOptions: Equatable, Codable {
    var style = ScanStyle.color
    var automatic = true
    var searchable = false
    var a4 = true
    var strength = 0.72
}
enum ScanEngine {
    private static let core = CIContext(options: [.cacheIntermediates: false])
    private static func source(_ page: Sheet, limit: Int) throws -> CGImage {
        try Task.checkCancellation()
        var edge = limit
        if page.isPicture {
            let size = try PDFEngine.dimensions(page)
            edge = min(edge, max(1, Int(max(size.width, size.height).rounded())))
        }
        let proof = try PDFEngine.preview(page, maxPixels: edge)
        guard let cg = proof.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            throw DeskError("无法读取原图。")
        }
        return cg
    }
    static func detect(_ sheet: Sheet) throws -> ScanQuad {
        let image = try source(sheet, limit: 1400)
        let request = VNDetectDocumentSegmentationRequest()
        let rectangles = VNDetectRectanglesRequest()
        rectangles.minimumSize = 0.28
        rectangles.minimumAspectRatio = 0.22
        rectangles.maximumObservations = 5
        rectangles.quadratureTolerance = 35
        rectangles.minimumConfidence = 0.55
        func region(_ item: VNRectangleObservation) -> ScanQuad {
            let points = [item.topLeft, item.topRight, item.bottomRight, item.bottomLeft].map {
                CGPoint(x: max(0,min(1,$0.x)), y: max(0,min(1,1-$0.y)))
            }
            return ScanQuad(points: points)
        }
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        if (try? handler.perform([request])) != nil, let text = request.results?.first {
            let quad = region(text)
            if text.confidence >= 0.45 && quad.valid && quad.area > 0.16 {
                return quad.insidePaper
            }
        }
        try Task.checkCancellation()
        try handler.perform([rectangles])
        let options = rectangles.results?.map(region).filter { $0.valid && $0.area >= 0.24 } ?? []
        return options.max(by: { $0.area < $1.area })?.insidePaper ?? .full
    }

    static func image(_ page: Sheet, options: ScanOptions, maxPixels: Int) throws -> CGImage {
        let region = try page.quad ?? (options.automatic ? detect(page) : .full)
        guard region.valid else { throw DeskError("扫描范围无效，请重新拖动四角。") }
        let edge = min(4800, max(64, maxPixels))
        let raw = try source(page, limit: edge)
        var result = CIImage(cgImage: raw)
        if region != .full {
            let coords = region.points.map { CIVector(x: $0.x * CGFloat(raw.width), y: (1-$0.y) * CGFloat(raw.height)) }
            result = result.applyingFilter("CIPerspectiveCorrection", parameters: [
                "inputTopLeft":coords[0], "inputTopRight":coords[1], "inputBottomRight":coords[2],
                "inputBottomLeft":coords[3], "inputCrop":true
            ])
        }
        try Task.checkCancellation()
        let bounds = result.extent
        guard bounds.width.isFinite, bounds.height.isFinite, min(bounds.width,bounds.height) >= 4,
              max(bounds.width,bounds.height) < 50_000 else { throw DeskError("校正后的区域太小或角度过大。") }
        let factor = min(1, CGFloat(edge) / max(bounds.width, bounds.height))
        if factor < 1 { result = result.transformed(by: .init(scaleX: factor, y: factor)) }
        let extent = result.extent
        let amount = max(0,min(1,options.strength))
        if options.style != .original {
            result = result.clampedToExtent().applyingFilter("CIDocumentEnhancer", parameters: ["inputAmount":amount]).cropped(to:extent)
            if options.style == .gray || options.style == .mono {
                result = result.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey:0])
            }
            if options.style == .mono {
                result = result.applyingFilter("CIColorThreshold", parameters: ["inputThreshold":0.12+0.43*amount])
            }
        }
        guard let image = core.createCGImage(result, from: extent, format:.RGBA8, colorSpace:CGColorSpace(name:CGColorSpace.sRGB)) else {
            throw DeskError("校正失败，请重试或调整范围。")
        }
        try Task.checkCancellation()
        return image
    }

    static func write(_ pages: [Sheet], options: ScanOptions, to target: URL) throws {
        let scratch = try Scratch()
        defer { scratch.clean() }
        let base = scratch.url("enhanced.pdf")
        guard !pages.isEmpty, let pdf = CGContext(base as CFURL, mediaBox:nil, nil) else { throw DeskError("无法创建扫描件。") }
        do {
            defer { pdf.closePDF() }
            for page in pages {
                try autoreleasepool {
                    let original = try image(page, options: options, maxPixels: 3300)
                    let w = CGFloat(original.width), h = CGFloat(original.height)
                    let paper = w > h ? CGSize(width:841.89,height:595.28) : CGSize(width:595.28,height:841.89)
                    let ratio = options.a4 ? min(paper.width/w,paper.height/h) : CGFloat(72.0/300.0)
                    var box = CGRect(origin: .zero, size: options.a4 ? paper : CGSize(width:w*ratio,height:h*ratio))
                    let data = Data(bytes:&box, count:MemoryLayout<CGRect>.size)
                    pdf.beginPDFPage([kCGPDFContextMediaBox:data] as CFDictionary)
                    defer { pdf.endPDFPage() }
                    pdf.setFillColor(CGColor(gray:1,alpha:1))
                    pdf.fill(box)
                    let frame = CGRect(x:(box.width-w*ratio)/2,y:(box.height-h*ratio)/2,width:w*ratio,height:h*ratio)
                    if options.style != .mono, let jpeg = jpeg(original) { pdf.draw(jpeg, in:frame) }
                    else { pdf.draw(original, in:frame) }
                }
            }
        }
        if options.searchable { try TextEngine.searchable(PDFEngine.load(base), to: target) }
        else { try FileManager.default.moveItem(at:base,to:target) }
    }
    static func preview(_ page: Sheet, options: ScanOptions, pixels: Int) throws -> NSImage {
        let proof = try image(page, options: options, maxPixels: pixels)
        let w = CGFloat(proof.width), h = CGFloat(proof.height)
        if !options.a4 { return NSImage(cgImage: proof, size: CGSize(width: w,height: h)) }
        let long = CGFloat(pixels), short = (long / sqrt(2)).rounded()
        let paper = w > h ? CGSize(width:long,height:short) : CGSize(width:short,height:long)
        let factor = min(paper.width/w, paper.height/h)
        guard let ctx = CGContext(data:nil,width:Int(paper.width),height:Int(paper.height),bitsPerComponent:8,
                                  bytesPerRow:0,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue)
        else { throw DeskError("无法生成扫描件预览。") }
        ctx.setFillColor(CGColor(gray:1,alpha:1)); ctx.fill(CGRect(origin:.zero,size:paper))
        ctx.draw(proof,in:CGRect(x:(paper.width-w*factor)/2,y:(paper.height-h*factor)/2,width:w*factor,height:h*factor))
        guard let cg = ctx.makeImage() else { throw DeskError("无法生成扫描件预览。") }
        return NSImage(cgImage:cg,size:paper)
    }
    private static func jpeg(_ image: CGImage) -> CGImage? {
        let data = NSMutableData()
        guard let writer = CGImageDestinationCreateWithData(data,UTType.jpeg.identifier as CFString,1,nil) else { return nil }
        CGImageDestinationAddImage(writer,image,[kCGImageDestinationLossyCompressionQuality:0.93] as CFDictionary)
        guard CGImageDestinationFinalize(writer), let source = CGImageSourceCreateWithData(data,nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source,0,nil)
    }
}

@MainActor extension Desk {
    func setQuad(_ value: ScanQuad?, on id: UUID) {
        guard value?.valid != false, let index = pages.firstIndex(where: { $0.id == id }),
              pages[index].quad != value else { return }
        checkpoint()
        pages[index].quad = value
    }
}
