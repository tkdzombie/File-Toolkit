import AppKit
import CoreImage
import Vision

struct MaskStroke: Equatable {
    let keep: Bool
    let width: CGFloat
    let points: [CGPoint]
}
enum Background: String, CaseIterable, Codable {
    case clear = "透明", white = "白", blue = "蓝", red = "红"
    var color: NSColor {
        switch self {
        case .clear: return .clear
        case .white: return .white
        case .blue: return .init(srgbRed:0.21,green:0.52,blue:0.89,alpha:1)
        case .red: return .init(srgbRed:0.85,green:0.11,blue:0.16,alpha:1)
        }
    }
}
enum MaskMode: String, CaseIterable, Codable {
    case subject = "主体", paper = "去白底", manual = "手动"
}
struct CutoutOptions: Equatable, Codable {
    var mode = MaskMode.subject
    var background = Background.clear
    var tolerance = 0.10
}

enum CutoutEngine {
    private static let failure = DeskError("无法分离主体，请试试“去白底”或“手动”。")
    private static let core = CIContext(options: [.cacheIntermediates:false])
    static func image(_ sheet: Sheet, options: CutoutOptions, maxPixels: Int = 4096) throws -> CGImage {
        let size = try PhotoOptions(width:maxPixels).size(for:sheet)
        let source = try PDFEngine.raster(sheet,size:size,fill:false,alpha:true)
        return try compose(source, options:options, strokes:sheet.maskEdits)
    }
    static func compose(_ source: CGImage, options: CutoutOptions, strokes: [MaskStroke]) throws -> CGImage {
        try Task.checkCancellation()
        let w = source.width, h = source.height
        let gray = CGColorSpaceCreateDeviceGray()
        let frame = CGRect(x:0,y:0,width:w,height:h)
        let space = CGColorSpace(name:CGColorSpace.sRGB)!
        guard let mask = CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:w,space:gray,bitmapInfo:0),
              let canvas = CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:0,space:space,
                                     bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else { throw failure }
        var foreground = source
        switch options.mode {
        case .subject:
            let handler = VNImageRequestHandler(cgImage:source,options:[:])
            let request = VNGenerateForegroundInstanceMaskRequest()
            guard (try? handler.perform([request])) != nil, let result = request.results?.first,
                  !result.allInstances.isEmpty else { throw failure }
            let buffer = try result.generateScaledMaskForImage(forInstances:result.allInstances,from:handler)
            let matte = CIImage(cvPixelBuffer:buffer)
            guard let map = core.createCGImage(matte, from:matte.extent, format:.L8, colorSpace:gray) else { throw failure }
            mask.draw(map,in:frame)
        case .paper:
            let flags = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.noneSkipLast.rawValue
            guard let rgb = CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:w*4,space:space,bitmapInfo:flags),
                  let pixels = rgb.data?.assumingMemoryBound(to:UInt8.self),
                  let alpha = mask.data?.assumingMemoryBound(to:UInt8.self) else { throw failure }
            rgb.setFillColor(CGColor(gray:1,alpha:1));rgb.fill(frame)
            rgb.draw(source,in:frame)
            let cutoff = max(0,min(220,Int(options.tolerance*255)))
            // Remove the white contribution from the RGB channels too. Without
            // this step, dark strokes acquire pale fringes over a new background.
            for row in 0..<h {
                if row % 50 == 0 { try Task.checkCancellation() }
                for i in (row*w)..<((row+1)*w) {
                    let j = i*4
                    let minimum = Int(min(pixels[j],pixels[j+1],pixels[j+2]))
                    let a = max(0,255-minimum-cutoff)*255/(255-cutoff)
                    alpha[i] = UInt8(a)
                    if a == 0 { continue }
                    for c in 0..<3 {
                        pixels[j+c] = UInt8(clamping:(Int(pixels[j+c])-255+a)*255/a)
                    }
                }
            }
            guard let corrected = rgb.makeImage() else { throw failure }
            foreground = corrected
        case .manual:
            mask.setFillColor(gray:1,alpha:1)
            mask.fill(frame)
        }
        mask.setLineCap(.round)
        mask.setLineJoin(.round)
        for stroke in strokes {
            try Task.checkCancellation()
            let values = stroke.points.map { CGPoint(x:$0.x*frame.width,y:(1-$0.y)*frame.height) }
            guard let first = values.first else { continue }
            let diameter = max(1,min(1,stroke.width)*min(frame.width,frame.height))
            mask.setFillColor(gray:stroke.keep ? 1:0,alpha:1)
            mask.setStrokeColor(gray:stroke.keep ? 1:0,alpha:1)
            mask.setLineWidth(diameter)
            mask.fillEllipse(in:CGRect(x:first.x-diameter/2,y:first.y-diameter/2,width:diameter,height:diameter))
            if values.count > 1 { mask.addLines(between:values); mask.strokePath() }
        }
        guard let layer = mask.makeImage() else { throw failure }
        canvas.clear(frame)
        if options.background != .clear { canvas.setFillColor(options.background.color.cgColor); canvas.fill(frame) }
        canvas.clip(to:frame,mask:layer)
        canvas.draw(foreground,in:frame)
        guard let final = canvas.makeImage() else { throw failure }
        return final
    }
}
@MainActor extension Desk {
    func paintMask(_ stroke: MaskStroke?, on id: UUID) {
        guard let i = pages.firstIndex(where: { $0.id == id }) else { return }
        if let stroke {
            guard !stroke.points.isEmpty else { return }
            checkpoint()
            pages[i].maskEdits.append(stroke)
        } else if !pages[i].maskEdits.isEmpty {
            checkpoint()
            pages[i].maskEdits.removeAll()
        }
    }
}
