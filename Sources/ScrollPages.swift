import AppKit
import ImageIO
import PDFKit

/// A unit is one oriented source pixel along the long axis. Every cut falls
/// between pixels. All parts of one strip share the same scale.
enum ScrollPages {
    static func partitions(_ ink:[Int],capacity:Int) throws -> [Range<Int>] {
        guard !ink.isEmpty, ink.count <= 100_000, capacity > 0, capacity <= 1_000_000 else {
            throw DeskError("图片尺寸无效。")
        }
        // A small scale adjustment is preferable to printing an almost empty
        // final sheet. Leave further slack on both sides for finding a gutter.
        let usual = capacity + capacity/28
        let limit = capacity + capacity/10
        let count = (ink.count+usual-1)/usual
        guard count <= 512 else { throw DeskError("图片过长或太窄，请先分段。") }
        if count == 1 { return [0..<ink.count] }
        var sums = [0]
        sums.reserveCapacity(ink.count+1)
        for value in ink { sums.append(sums.last! + min(4096,max(0,value))) }
        let radius = min(12,max(1,capacity/280))
        func disturbance(_ position:Int,_ r:Int) -> Int {
            sums[min(ink.count,position+r)] - sums[max(0,position-r)]
        }
        var ranges = [Range<Int>]()
        var start = 0
        for left in stride(from:count,through:2,by:-1) {
            try Task.checkCancellation()
            let remaining = ink.count-start
            let step = (remaining+left/2)/left
            let ideal = start+step
            let tolerance = max(1,step/7)
            let first = max(start+1,ideal-tolerance,ink.count-(left-1)*limit)
            let last = min(start+limit,ideal+tolerance,ink.count-(left-1))
            guard first <= last else { throw DeskError("无法计算分页位置。") }
            var best = first, score = Int.max
            for cut in first...last {
                // Prefer a clear boundary, then a quiet neighbourhood, then
                // balanced paper coverage. Dense photos fall back to the centre.
                let close = disturbance(cut,1)
                let nearby = disturbance(cut,radius)
                let here = (close*12 + nearby)*80 + abs(cut-ideal)*64/tolerance
                if here < score { best = cut; score = here }
            }
            ranges.append(start..<best)
            start = best
        }
        ranges.append(start..<ink.count)
        return ranges
    }
}

extension ScrollPages {
    private static let unreadable = DeskError("无法读取长图，请确认图片完整且尺寸有效。")
    private static let invalid = DeskError("长图分页失败，请检查纸张和边距。")

    private static func oriented(_ photo:Sheet) throws -> CGImage {
        guard photo.isPicture, photo.notes.isEmpty else { throw DeskError("请先导出已签注的页面，再选择图片分页。") }
        if photo.isSVG {
            let size = try PDFEngine.dimensions(photo)
            let grid = CGSize(width:max(1,size.width.rounded()),height:max(1,size.height.rounded()))
            return try PDFEngine.raster(photo,size:grid,fill:false,alpha:false)
        }
        guard let src = CGImageSourceCreateWithURL(photo.source as CFURL,nil),
              photo.index >= 0, photo.index < CGImageSourceGetCount(src),
              let info = CGImageSourceCopyPropertiesAtIndex(src,photo.index,nil) as? [CFString:Any],
              let w = info[kCGImagePropertyPixelWidth] as? Int, let h = info[kCGImagePropertyPixelHeight] as? Int,
              min(w,h)>0, Sheet.full.contains(photo.crop), !photo.crop.isEmpty else { throw unreadable }
        // Decode the native grid once. Do not apply the ordinary 12k thumbnail
        // limit to a 20k-high screenshot before cutting it into printable pieces.
        guard max(w,h) <= 100_000, w*h <= 54_000_000 else {
            throw DeskError("长图超过 5400 万像素或单边超过 10 万像素，请先缩小。")
        }
        let options:[CFString:Any] = [kCGImageSourceCreateThumbnailFromImageAlways:true,
                                      kCGImageSourceCreateThumbnailWithTransform:true,
                                      kCGImageSourceThumbnailMaxPixelSize:max(w,h)]
        guard let raw = CGImageSourceCreateThumbnailAtIndex(src,photo.index,options as CFDictionary),
              raw.width * raw.height == w*h, CGImageSourceGetStatusAtIndex(src,photo.index) == .statusComplete
        else { throw unreadable }
        let turns = (photo.turns%4+4)%4
        let width = turns%2 == 0 ? raw.width : raw.height
        let height = turns%2 == 0 ? raw.height : raw.width
        let left = (CGFloat(width)*photo.crop.minX).rounded(), right = (CGFloat(width)*photo.crop.maxX).rounded()
        let bottom = (CGFloat(height)*(1-photo.crop.maxY)).rounded(), top = (CGFloat(height)*(1-photo.crop.minY)).rounded()
        let size = CGSize(width:right-left,height:top-bottom)
        guard min(size.width,size.height)>0,
              let ctx = CGContext(data:nil,width:Int(size.width),height:Int(size.height),bitsPerComponent:8,bytesPerRow:0,
                                  space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue)
        else { throw unreadable }
        ctx.setFillColor(CGColor(gray:1,alpha:1))
        ctx.fill(CGRect(origin:.zero,size:size))
        ctx.translateBy(x:-left,y:-bottom)
        switch turns {
        case 1: ctx.translateBy(x:0,y:CGFloat(raw.width))
        case 2: ctx.translateBy(x:CGFloat(raw.width),y:CGFloat(raw.height))
        case 3: ctx.translateBy(x:CGFloat(raw.height),y:0)
        default: break
        }
        ctx.rotate(by:-CGFloat(turns)*(.pi/2))
        ctx.interpolationQuality = .none
        ctx.draw(raw,in:CGRect(x:0,y:0,width:raw.width,height:raw.height))
        guard let image = ctx.makeImage() else { throw unreadable }
        return image
    }

    // Count high-contrast edges across each possible cut. Unlike looking for
    // white only, this also locates clear space in dark-mode screenshots.
    private static func profile(_ image:CGImage,horizontal:Bool) throws -> [Int] {
        let n = max(image.width,image.height)
        let cross = min(384,image.width,image.height)
        let w = horizontal ? n : cross, h = horizontal ? cross : n
        guard let ctx = CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:0,
                                  space:CGColorSpaceCreateDeviceGray(),bitmapInfo:CGImageAlphaInfo.none.rawValue),
              let start = ctx.data?.assumingMemoryBound(to:UInt8.self) else { throw unreadable }
        ctx.interpolationQuality = .low
        ctx.draw(image,in:CGRect(x:0,y:0,width:w,height:h))
        defer { withExtendedLifetime(ctx) {} }
        let stride = ctx.bytesPerRow
        let step = horizontal ? stride : 1
        var ink = [Int](repeating:0,count:n)
        for i in 0..<n {
            if i%256 == 0 { try Task.checkCancellation() }
            let offset = i*(horizontal ? 1 : stride)
            var previous = Int(start[offset])
            var energy = 0
            for x in 1..<cross {
                let value = Int(start[offset+x*step])
                energy += min(96,max(0,abs(value-previous)-9))
                previous = value
            }
            ink[i] = energy
        }
        return ink
    }

    static func write(_ sheet:Sheet,paper:LayoutPaper,margin:CGFloat,to output:URL) throws -> [Range<Int>] {
        guard (0...72).contains(margin), try FileStamp(output)==nil else { throw invalid }
        let input = try InputSnapshot([sheet])
        let image = try oriented(sheet)
        try Task.checkCancellation()
        let horizontal = image.width > image.height
        let short = min(image.width,image.height)
        let format = paper.size
        let size = horizontal ? CGSize(width:format.height,height:format.width) : format
        let normal = (format.width-2*margin)/CGFloat(short)
        let capacity = Int(floor((format.height-2*margin)/normal))
        let ranges = try partitions(profile(image,horizontal:horizontal),capacity:capacity)
        guard let largest = ranges.map(\.count).max() else { throw invalid }
        let scale = min(normal,(format.height-2*margin)/CGFloat(largest))
        let work = try Scratch()
        defer { work.clean() }
        let temp = work.url("strip.pdf")
        var frame = CGRect(origin:.zero,size:size)
        do {
            guard let ctx = CGContext(temp as CFURL,mediaBox:&frame,nil) else { throw invalid }
            defer { ctx.closePDF() }
            for range in ranges {
                try Task.checkCancellation()
                try autoreleasepool {
                    let part = horizontal ? CGRect(x:range.lowerBound,y:0,width:range.count,height:short) :
                        CGRect(x:0,y:range.lowerBound,width:short,height:range.count)
                    guard let tile = image.cropping(to:part), tile.width == Int(part.width), tile.height == Int(part.height) else {
                        throw invalid
                    }
                    let w = part.width*scale, h = part.height*scale
                    let x = horizontal && ranges.count > 1 ? margin : (size.width-w)/2
                    let y = !horizontal && ranges.count > 1 ? size.height-margin-h : (size.height-h)/2
                    ctx.beginPDFPage(nil)
                    ctx.setFillColor(CGColor(gray:1,alpha:1))
                    ctx.fill(frame)
                    ctx.draw(tile,in:CGRect(x:x,y:y,width:w,height:h))
                    ctx.endPDFPage()
                }
            }
        }
        guard CGPDFDocument(temp as CFURL)?.numberOfPages == ranges.count else { throw invalid }
        try input.validate()
        try Task.checkCancellation()
        try FileManager.default.moveItem(at:temp,to:output)
        return ranges
    }
}
