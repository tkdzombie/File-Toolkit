import AppKit
import CoreText
import PDFKit

enum NoteKind: String, CaseIterable {
    case move = "移动", text = "文字", ink = "手写", highlight = "高亮", frame = "方框"
    case tick = "打勾", cross = "打叉", arrow = "箭头", stamp = "图片", cover = "遮盖"
    case rewrite = "替换"
    case underline = "下划线", strike = "删除线", wave = "波浪线"
    static let markups:[Self] = [.highlight,.underline,.strike,.wave]
    var isMarkup: Bool { subtype != nil }
    var defaultColor:NoteColor {
        switch self {
        case .highlight: return .gold
        case .strike,.wave: return .red
        case .underline: return .blue
        default: return .black
        }
    }
    var subtype:String? {
        switch self {
        case .highlight: return "Highlight"
        case .underline: return "Underline"
        case .strike: return "StrikeOut"
        case .wave: return "Squiggly"
        default: return nil
        }
    }
    var symbol: String {
        switch self {
        case .move: return "arrow.up.and.down.and.arrow.left.and.right"
        case .text: return "textformat"
        case .ink: return "signature"
        case .highlight: return "highlighter"
        case .underline: return "underline"
        case .strike: return "strikethrough"
        case .wave: return "scribble"
        case .frame: return "rectangle"
        case .tick: return "checkmark"
        case .cross: return "xmark"
        case .arrow: return "arrow.up.right"
        case .stamp: return "photo"
        case .cover: return "rectangle.fill"
        case .rewrite: return "pencil.line"
        }
    }
}
enum NoteColor: String, CaseIterable {
    case black = "黑", red = "红", blue = "蓝", green = "绿", gold = "黄"
    var value: NSColor {
        switch self {
        case .black: return .black
        case .red: return NSColor(srgbRed: 0.82, green: 0.1, blue: 0.13, alpha: 1)
        case .blue: return NSColor(srgbRed: 0.12, green: 0.28, blue: 0.77, alpha: 1)
        case .green: return NSColor(srgbRed: 0.02, green: 0.54, blue: 0.32, alpha: 1)
        case .gold: return NSColor(srgbRed: 1, green: 0.80, blue: 0.03, alpha: 1)
        }
    }
}

struct NoteBrush: Equatable {
    var kind: NoteKind = .text
    var color: NoteColor = .black
    var value = ""
    var size: CGFloat = 17
    var thickness: CGFloat = 2
    var image: Data?
    var aspect: CGFloat = 1
}

/// Stored in normalized coordinates of the full rotated sheet. A new crop clips
/// the view without detaching a note from the underlying content.
struct PageNote: Identifiable, Equatable {
    var id = UUID()
    var kind: NoteKind
    var box: CGRect
    var color: NoteColor = .black
    var value: String = ""
    var points: [CGPoint] = []
    var image: Data?
    var width: CGFloat = 0.0035
    var turns = 0
    // Each line of a text selection has its own quad. The envelope is used
    // only for clamping movement, never as one large painted rectangle.
    var lines = [CGRect]()
    var comment = ""
    var regions:[CGRect] { lines.isEmpty ? [box] : lines }

    mutating func rotate() {
        box = CGRect(x: 1 - box.maxY, y: box.minX, width: box.height, height: box.width)
        lines = lines.map { CGRect(x:1-$0.maxY,y:$0.minX,width:$0.height,height:$0.width) }
        points = points.map { CGPoint(x: 1-$0.y, y: $0.x) }
        turns = (turns + 1) % 4
    }
    func moved(dx: CGFloat, dy: CGFloat) -> Self {
        var copy = self
        let x = min(max(dx, -box.minX), 1 - box.maxX)
        let y = min(max(dy, -box.minY), 1 - box.maxY)
        copy.box = box.offsetBy(dx: x, dy: y)
        copy.lines = lines.map { $0.offsetBy(dx:x,dy:y) }
        copy.points = points.map { CGPoint(x: $0.x + x, y: $0.y + y) }
        return copy
    }
    func displayBox(_ bounds: CGRect, crop: CGRect, region:CGRect? = nil) -> CGRect {
        let box = region ?? self.box
        return CGRect(x: bounds.minX + (box.minX - crop.minX) * bounds.width / crop.width,
               y: bounds.minY + (crop.maxY - box.maxY) * bounds.height / crop.height,
               width: bounds.width * box.width / crop.width, height: bounds.height * box.height / crop.height)
    }
    func draw(_ ctx: CGContext, in bounds: CGRect, crop: CGRect) {
        let target = displayBox(bounds, crop: crop)
        guard !target.isNull, target.width.isFinite, target.height.isFinite else { return }
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.clip(to: bounds)
        let tint = color.value.cgColor
        ctx.setFillColor(tint)
        ctx.setStrokeColor(tint)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        let weight = min(bounds.width / crop.width, bounds.height / crop.height) * width
        ctx.setLineWidth(weight)
        func convert(_ p: CGPoint) -> CGPoint {
            CGPoint(x: bounds.minX + (p.x - crop.minX) * bounds.width / crop.width,
                    y: bounds.minY + (crop.maxY - p.y) * bounds.height / crop.height)
        }
        switch kind {
        case .move: return
        case .cover:
            ctx.setShouldAntialias(false)
            ctx.setBlendMode(.copy)
            ctx.setFillColor(CGColor(gray: 0, alpha: 1))
            ctx.fill(target.insetBy(dx: -0.5, dy: -0.5).integral)
        case .frame:
            ctx.stroke(target)
        case .highlight:
            ctx.setBlendMode(.multiply)
            ctx.setAlpha(0.38)
            for rect in regions { ctx.fill(displayBox(bounds,crop:crop,region:rect)) }
        case .underline, .strike, .wave:
            for rect in regions {
                let path = markupLine(in:displayBox(bounds,crop:crop,region:rect),weight:weight)
                ctx.setLineWidth(path.width)
                ctx.addLines(between:path.points)
                ctx.strokePath()
            }
        case .ink, .arrow:
            let path = points.map(convert)
            guard let start = path.first, let end = path.last else { return }
            ctx.move(to: start)
            for point in path.dropFirst() { ctx.addLine(to: point) }
            if kind == .arrow {
                let angle = atan2(end.y - start.y, end.x - start.x)
                let length = min(6 * weight, hypot(end.y - start.y, end.x - start.x) / 2)
                for delta in [-0.5, 0.5] {
                    ctx.move(to: end)
                    ctx.addLine(to: CGPoint(x: end.x - length*cos(angle+delta), y: end.y - length*sin(angle+delta)))
                }
            }
            ctx.strokePath()
        case .tick, .cross, .text, .stamp, .rewrite:
            guard !target.isEmpty else { return }
            if kind == .rewrite {
                ctx.saveGState()
                ctx.setShouldAntialias(false)
                ctx.setFillColor(CGColor(gray:1, alpha:1))
                ctx.fill(target.integral)
                ctx.restoreGState()
            }
            ctx.translateBy(x: target.midX, y: target.midY)
            ctx.rotate(by: -.pi / 2 * CGFloat(turns))
            let w = turns % 2 == 0 ? target.width : target.height
            let h = turns % 2 == 0 ? target.height : target.width
            let region = CGRect(x: -w/2, y: -h/2, width: w, height: h)
            if kind == .stamp, let image, let data = CGImageSourceCreateWithData(image as CFData, nil),
               let cg = CGImageSourceCreateImageAtIndex(data, 0, nil) {
                ctx.interpolationQuality = .high
                ctx.draw(cg, in: region)
            } else if (kind == .text || kind == .rewrite) && !value.isEmpty {
                let line = Self.line(value, color)
                let glyphs = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
                guard !glyphs.isEmpty else { return }
                let scale = min(w/glyphs.width, h/glyphs.height * (kind == .rewrite ? 0.70 : 1))
                ctx.scaleBy(x: scale, y: scale)
                ctx.textMatrix = .identity
                ctx.textPosition = CGPoint(x: -glyphs.midX, y: -glyphs.midY)
                CTLineDraw(line, ctx)
            } else if kind == .tick {
                ctx.move(to: CGPoint(x: -w/2, y: -h*0.01))
                ctx.addLine(to: CGPoint(x: -w*0.14, y: -h*0.42))
                ctx.addLine(to: CGPoint(x: w/2, y: h*0.43))
                ctx.strokePath()
            } else if kind == .cross {
                ctx.move(to: CGPoint(x: -w/2, y: -h/2)); ctx.addLine(to: CGPoint(x: w/2, y: h/2))
                ctx.move(to: CGPoint(x: -w/2, y: h/2)); ctx.addLine(to: CGPoint(x: w/2, y: -h/2))
                ctx.strokePath()
            }
        }
    }
    static func line(_ value: String, _ color: NoteColor) -> CTLine {
        CTLineCreateWithAttributedString(NSAttributedString(string: value, attributes: [
            .font: NSFont.systemFont(ofSize: 64), .foregroundColor: color.value
        ]))
    }
}

extension Sheet {
    var basePage: Sheet { var page = self; page.notes = []; return page }
    var covered: Bool { notes.contains { $0.kind == .cover || $0.kind == .rewrite } }
    var hasVisibleCover: Bool { notes.contains { $0.kind == .cover && !$0.box.intersection(crop).isEmpty } }
    func drawNotes(_ context: CGContext, in bounds: CGRect) {
        for note in notes where note.kind != .cover { note.draw(context, in: bounds, crop: crop) }
        for note in notes where note.kind == .cover { note.draw(context, in: bounds, crop: crop) }
    }
}

extension Desk {
    func applyNote(_ item: PageNote, on id: UUID) {
        guard let row = pages.firstIndex(where: { $0.id == id }), busy == nil else { return }
        var items = pages[row].notes
        if let i = items.firstIndex(where: { $0.id == item.id }) {
            guard items[i] != item else { return }
            items[i] = item
        } else { items.append(item) }
        checkpoint()
        pages[row].notes = items
        activeNote = item.id
    }
    func removeNote(_ id: UUID) {
        guard busy == nil, current?.notes.contains(where: { $0.id == id }) == true else { return }
        checkpoint()
        pages[index].notes.removeAll { $0.id == id }
        activeNote = nil
    }
}
