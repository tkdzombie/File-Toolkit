import AppKit
import CoreText

/// Rebuild a slide's text as DrawingML objects. Only the already rendered,
/// visible portion of the source becomes the background (never a hidden copy).
struct SlideText {
    struct Entry {
        let box: TextEngine.Box
        let color: Int
    }
    let background: CGImage
    let entries: [Entry]

    init(_ image: CGImage, boxes: [TextEngine.Box]) throws {
        guard !boxes.isEmpty else { background = image; entries = []; return }
        let width = image.width, height = image.height
        let page = CGRect(x: 0, y: 0, width: width, height: height)
        let info = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.noneSkipLast.rawValue
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: 4 * width, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: info), let data = context.data else { throw DeskError("无法创建幻灯片背景。") }
        context.draw(image, in: page)
        let pixels = data.assumingMemoryBound(to: UInt8.self)
        var result = [Entry]()
        for box in boxes {
            try Task.checkCancellation()
            let rect = box.rect.applying(.init(scaleX: page.width, y: page.height)).integral.intersection(page)
            guard !rect.isEmpty else { continue }
            let colors = Self.colors(pixels, width: width, area: rect)
            let c = colors.paper
            context.setFillColor(red: CGFloat(c >> 16) / 255, green: CGFloat((c >> 8) & 255) / 255,
                                 blue: CGFloat(c & 255) / 255, alpha: 1)
            let cover = CGRect(x: rect.minX, y: page.height - rect.maxY, width: rect.width, height: rect.height)
            context.fill(cover.insetBy(dx: -1, dy: -1))
            result.append(Entry(box: box, color: colors.ink))
        }
        guard let cleaned = context.makeImage() else { throw DeskError("幻灯片无法写入。") }
        background = cleaned
        entries = result
    }

    // Use the most frequent shade as paper and the most frequent contrasting
    // cluster as ink. This works for light text on a coloured title bar too.
    private static func colors(_ pixels: UnsafePointer<UInt8>, width: Int, area: CGRect) -> (paper: Int, ink: Int) {
        let step = max(1, Int(sqrt(area.width * area.height / 4096)))
        var counts: [Int: Int] = [:], paper = 0xffffff, peak = 0
        for y in stride(from: Int(area.minY), to: Int(area.maxY), by: step) {
            for x in stride(from: Int(area.minX), to: Int(area.maxX), by: step) {
                let offset = (y * width + x) * 4
                let rgb = (Int(pixels[offset]) << 16) | (Int(pixels[offset+1]) << 8) | Int(pixels[offset+2])
                let key = rgb & 0xfcfcfc
                counts[key, default: 0] += 1
                if let n = counts[key], n > peak { peak = n; paper = rgb }
            }
        }
        let r = paper >> 16, g = (paper >> 8) & 255, b = paper & 255
        var ink = r + g + b > 384 ? 0 : 0xffffff, best = 0
        for (rgb, n) in counts {
            let dr = (rgb >> 16) - r, dg = ((rgb >> 8) & 255) - g, db = (rgb & 255) - b
            let delta = dr*dr + dg*dg + db*db
            if delta < 2048 { continue }
            let score = delta * n
            if score > best || (score == best && rgb < ink) { ink = rgb; best = score }
        }
        return (paper, ink)
    }

    func shapes(frame: CGRect) -> String {
        var shapes = ""
        for (i, entry) in entries.enumerated() {
            let box = entry.box
            let bounds = box.rect.applying(.init(scaleX: frame.width, y: frame.height))
                .offsetBy(dx: frame.minX, dy: frame.minY)
            let isSideways = box.turns % 2 != 0
            let w = isSideways ? bounds.height : bounds.width
            let h = isSideways ? bounds.width : bounds.height
            let font = CTFontCreateWithName("PingFangSC-Regular" as CFString, 100, nil)
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: box.text, attributes: [.font: font]))
            let textWidth = max(1, CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil)))
            // 12700 EMU per point. Leave room for font substitution when opened
            // on a computer that doesn't have the source font.
            let size = min(40_000, max(100, Int(min(w * 99 / textWidth, h * 0.84) / 127)))
            let along = isSideways ? min(bounds.midY-frame.minY, frame.maxY-bounds.midY) :
                min(bounds.midX-frame.minX, frame.maxX-bounds.midX)
            let width = min(w * 1.055, max(1, along * 2))
            let x = Int(bounds.midX - width / 2), y = Int(bounds.midY - h / 2)
            let color = String(format: "%06X", entry.color)
            let raw = box.text.unicodeScalars.filter { $0.value >= 32 && $0.value != 0xfffe && $0.value != 0xffff }
            let value = String(raw).replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
            shapes += """
            <p:sp><p:nvSpPr><p:cNvPr id="\(i+3)" name="文本 \(i+1)"/><p:cNvSpPr txBox="1"/><p:nvPr/></p:nvSpPr>
            <p:spPr><a:xfrm rot="\(box.turns * 5_400_000)"><a:off x="\(x)" y="\(y)"/>
            <a:ext cx="\(max(1, Int(width)))" cy="\(max(1, Int(h)))"/></a:xfrm>
            <a:prstGeom prst="rect"><a:avLst/></a:prstGeom><a:noFill/><a:ln><a:noFill/></a:ln></p:spPr>
            <p:txBody><a:bodyPr wrap="none" lIns="0" tIns="0" rIns="0" bIns="0" anchor="ctr"><a:noAutofit/></a:bodyPr>
            <a:lstStyle/><a:p><a:pPr algn="ctr"><a:buNone/></a:pPr>
            <a:r><a:rPr lang="zh-CN" sz="\(size)"><a:solidFill><a:srgbClr val="\(color)"/></a:solidFill>
            <a:latin typeface="Arial"/><a:ea typeface="PingFang SC"/></a:rPr><a:t>\(value)</a:t></a:r>
            </a:p></p:txBody></p:sp>
            """
        }
        return shapes
    }
}
