import AppKit
import CoreText

enum VisualComparison {
    struct Proof {
        let left: CGImage?
        let right: CGImage?
        let blocks: [CGRect]  // normalized, top-left; both images share one reference grid
        let resized: Bool
        var status: String {
            if left == nil { return "新增页面" }
            if right == nil { return "缺少页面" }
            if resized { return "页面尺寸变化" }
            return blocks.isEmpty ? "未见明显差异" : "画面有变化"
        }
    }

    static func page(_ pair:DocumentPair,at index:Int,tolerance:Int) throws -> Proof {
        guard index >= 0 && index < pair.count else { throw DeskError("没有此比对页。") }
        let first = pair.left.indices.contains(index) ? pair.left[index] : nil
        let second = pair.right.indices.contains(index) ? pair.right[index] : nil
        let a = try first.map(PDFEngine.dimensions) ?? .zero
        let b = try second.map(PDFEngine.dimensions) ?? .zero
        let extent = CGSize(width:max(a.width,b.width),height:max(a.height,b.height))
        let scale = 1728/max(extent.width,extent.height)
        guard scale.isFinite, scale > 0 else { throw DeskError("页面尺寸无效。") }
        let w = max(1,Int((extent.width*scale).rounded())), h = max(1,Int((extent.height*scale).rounded()))
        func image(_ sheet:Sheet?,_ size:CGSize) throws -> CGImage? {
            guard let sheet else { return nil }
            // Do not normalize both to a full-bleed image. A change in the paper
            // size or margins should remain visible.
            let fw = max(1,Int((size.width*scale).rounded())), fh = max(1,Int((size.height*scale).rounded()))
            let cg = try PDFEngine.raster(sheet,size:CGSize(width:fw,height:fh),fill:false,alpha:false)
            if fw == w && fh == h { return cg }
            guard let ctx = CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:0,
                                      space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue) else {
                throw DeskError("无法比较页面。")
            }
            ctx.setFillColor(CGColor(gray:1,alpha:1)); ctx.fill(CGRect(x:0,y:0,width:w,height:h))
            ctx.draw(cg,in:CGRect(x:0,y:h-fh,width:fw,height:fh))
            guard let result = ctx.makeImage() else { throw DeskError("无法绘制比对页。") }
            return result
        }
        try Task.checkCancellation()
        let left = try image(first,a), right = try image(second,b)
        guard let lhs = left, let rhs = right else {
            return Proof(left:left,right:right,blocks:[],resized:false)
        }
        let resized = abs(a.width-b.width) > 0.1 || abs(a.height-b.height) > 0.1
        let boxes = try changed(lhs,rhs,threshold:min(255,max(0,tolerance)))
        return Proof(left:lhs,right:rhs,blocks:boxes,resized:resized)
    }

    private static func changed(_ left:CGImage,_ right:CGImage,threshold:Int) throws -> [CGRect] {
        let width = left.width, height = left.height
        guard width == right.width, height == right.height, left.bitsPerPixel == 32, right.bitsPerPixel == 32,
              let lData = left.dataProvider?.data, let rData = right.dataProvider?.data,
              CFDataGetLength(lData) >= left.bytesPerRow * height, CFDataGetLength(rData) >= right.bytesPerRow * height,
              let lBase = CFDataGetBytePtr(lData), let rBase = CFDataGetBytePtr(rData) else {
            throw DeskError("无法读取像素。")
        }
        defer { withExtendedLifetime((lData,rData)) {} }
        let unit = 18, columns = (width+unit-1)/unit
        var result = [CGRect]()
        for top in stride(from:0,to:height,by:unit) {
            try Task.checkCancellation()
            let end = min(top+unit,height)
            var cells = [Int](repeating:0,count:columns+1)
            for y in top..<end {
                let a = lBase.advanced(by:left.bytesPerRow*y)
                let b = rBase.advanced(by:right.bytesPerRow*y)
                if memcmp(a,b,width*4) == 0 { continue }
                for x in 0..<width {
                    let p = x*4
                    if abs(Int(a[p])-Int(b[p])) > threshold ||
                        abs(Int(a[p+1])-Int(b[p+1])) > threshold ||
                        abs(Int(a[p+2])-Int(b[p+2])) > threshold { cells[x/unit] += 1 }
                }
            }
            var start = -1
            for column in 0...columns {
                if cells[column] > (threshold >= 32 ? 3 : 0) {
                    if start < 0 { start = column*unit }
                } else if start >= 0 {
                    let box = CGRect(x:start,y:top,width:min(width,column*unit)-start,height:end-top)
                    result.append(box.applying(CGAffineTransform(scaleX:1/CGFloat(width),y:1/CGFloat(height))))
                    start = -1
                }
            }
        }
        // Merge adjacent runs before outlining, so tile edges never cross the
        // middle of a changed digit or punctuation mark.
        var joined = [CGRect]()
        for block in result {
            if let index = joined.lastIndex(where: { prior in
                abs(prior.maxY - block.minY) < 0.000001 && prior.maxX > block.minX && prior.minX < block.maxX &&
                abs(prior.width - block.width) < 0.04 && prior.height < 0.12
            }) { joined[index] = joined[index].union(block) }
            else { joined.append(block) }
        }
        return joined
    }

    static func write(_ pair:DocumentPair,to url:URL,tolerance:Int,only:Int? = nil) throws {
        let scratch = try Scratch()
        defer { scratch.clean() }
        let raw = scratch.url("side-by-side.pdf")
        try draw(pair,to:raw,tolerance:tolerance,only:only)
        try ChineseText.finish(raw,to:url)
    }

    private static func draw(_ pair:DocumentPair,to url:URL,tolerance:Int,only:Int?) throws {
        let size = LayoutPaper.a3.size
        var media = CGRect(x:0,y:0,width:size.height,height:size.width)
        guard pair.count > 0, only.map({(0..<pair.count).contains($0)}) ?? true,
              let ctx = CGContext(url as CFURL,mediaBox:&media,nil) else { throw DeskError("无法生成页面比对。") }
        defer { ctx.closePDF() }
        for i in 0..<pair.count where only == nil || i == only {
            try Task.checkCancellation()
            try autoreleasepool {
                let proof = try page(pair,at:i,tolerance:tolerance)
                ctx.beginPDFPage(nil)
                defer { ctx.endPDFPage() }
                let mid = media.midX
                let ink = NSColor(srgbRed:0.11,green:0.14,blue:0.25,alpha:1)
                let red = NSColor(srgbRed:0.86,green:0.15,blue:0.22,alpha:1)
                let green = NSColor(srgbRed:0,green:0.58,blue:0.37,alpha:1)
                func title(_ string:String,_ x:CGFloat,_ y:CGFloat,_ font:CGFloat,_ color:NSColor) {
                    func line(_ s:String) -> CTLine {
                        CTLineCreateWithAttributedString(NSAttributedString(string:s,attributes:[
                            .font:NSFont.systemFont(ofSize:font,weight:.medium),.foregroundColor:color
                        ]))
                    }
                    let line = CTLineCreateTruncatedLine(line(string),mid-60,.middle,line("…")) ?? line(string)
                    ctx.textMatrix = .identity
                    ctx.textPosition = CGPoint(x:x,y:y)
                    CTLineDraw(line,ctx)
                }
                ctx.setFillColor(CGColor(gray:0.965,alpha:1)); ctx.fill(media)
                title("页面比对    \(i+1) / \(pair.count)    ·    \(proof.status)",23,media.maxY-31,17,ink)
                for isLeft in [true,false] {
                    let color = isLeft ? red : green
                    let offset = isLeft ? 0 : mid
                    let name = isLeft ? "原版    " + pair.leftName : "新版    " + pair.rightName
                    title(name,offset+23,media.maxY-57,13,color)
                    let area = CGRect(x:offset+23,y:22,width:mid-46,height:media.height-97)
                    guard let cg = isLeft ? proof.left : proof.right else {
                        title("无对应页",area.midX-36,area.midY,14,ink)
                        continue
                    }
                    let ratio = min(area.width/CGFloat(cg.width),area.height/CGFloat(cg.height))
                    let width = CGFloat(cg.width)*ratio, height = CGFloat(cg.height)*ratio
                    let box = CGRect(x:area.midX-width/2,y:area.midY-height/2,width:width,height:height)
                    ctx.draw(cg,in:box)
                    ctx.setFillColor(color.withAlphaComponent(0.25).cgColor)
                    ctx.setStrokeColor(color.withAlphaComponent(0.50).cgColor)
                    ctx.setLineWidth(0.4)
                    for block in proof.blocks {
                        let rect = CGRect(x:box.minX+block.minX*width, y:box.maxY-block.maxY*height,
                                          width:block.width*width,height:block.height*height)
                        ctx.fill(rect)
                        if proof.blocks.count < 80 { ctx.stroke(rect) }
                    }
                }
            }
        }
    }
}
