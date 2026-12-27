import SwiftUI

struct NoteSurface {
    let size: CGSize
    let crop: CGRect
    private var full: CGSize { CGSize(width: size.width / crop.width, height: size.height / crop.height) }

    // AppKit's drawing coordinates start at bottom left.
    func normalize(_ point: CGPoint) -> CGPoint {
        let x = min(1, max(0, point.x / max(1, size.width)))
        let y = min(1, max(0, point.y / max(1, size.height)))
        return CGPoint(x: crop.minX + crop.width * x, y: crop.minY + crop.height * (1-y))
    }

    func make(brush: NoteBrush, points: [CGPoint]) throws -> PageNote? {
        guard let begin = points.first, let end = points.last, size.width > 0, size.height > 0 else { return nil }
        let kind = brush.kind
        let strokes = kind == .ink ? points : [begin, end]
        var minX = begin.x, minY = begin.y, maxX = begin.x, maxY = begin.y
        for p in strokes {
            minX = min(minX, p.x); minY = min(minY, p.y)
            maxX = max(maxX, p.x); maxY = max(maxY, p.y)
        }
        var box = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
        let dx = box.width * full.width, dy = box.height * full.height
        let side = min(full.width, full.height)
        let title = brush.value.trimmingCharacters(in: .whitespacesAndNewlines)
        switch kind {
        case .move, .rewrite: return nil
        case .ink, .arrow:
            if hypot(dx,dy) < 2 { return nil }
            box = box.insetBy(dx: -1/full.width, dy: -1/full.height).intersection(crop)
        case .highlight, .underline, .strike, .wave, .cover, .frame:
            if min(dx, dy) < 2 { return nil }
        case .text, .stamp, .tick, .cross:
            var h = max(3, side * brush.size / 595)
            var ratio: CGFloat = 1
            if kind == .text {
                guard !title.isEmpty else { throw DeskError("请先在右侧输入文字。") }
                let bounds = CTLineGetBoundsWithOptions(PageNote.line(title, brush.color), .useGlyphPathBounds)
                guard bounds.width > 0, bounds.height > 0 else { throw DeskError("请输入可显示的文字。") }
                ratio = bounds.width / bounds.height
                h *= bounds.height / 64
            }
            if kind == .stamp {
                guard brush.image != nil else { throw DeskError("请先选择要放置的图片。") }
                ratio = brush.aspect
                h = min(size.height * 0.25, size.width * 0.35 / ratio)
            }
            let dragged = dx > 6 && dy > 6
            h = min(dragged ? min(dx / ratio, dy) : h, size.height, size.width / ratio)
            let w = h * ratio / full.width
            h /= full.height
            var x = dragged ? box.midX - w/2 : begin.x
            var y = dragged ? box.midY - h/2 : begin.y - h/2
            if !dragged && kind != .text { x -= w/2 }
            x = min(max(x, crop.minX), crop.maxX - w)
            y = min(max(y, crop.minY), crop.maxY - h)
            box = CGRect(x: x, y: y, width: w, height: h)
        }
        return PageNote(kind: kind, box: box, color: brush.color, value: kind == .text ? title : "",
                        points: (kind == .ink || kind == .arrow) ? strokes : [],
                        image: kind == .stamp ? brush.image : nil, width: brush.thickness / 595)
    }
}

struct NoteCanvas: NSViewRepresentable {
    @EnvironmentObject var desk: Desk
    let page: Sheet
    func makeNSView(context: Context) -> NoteView {
        let view = NoteView()
        view.setAccessibilityElement(true)
        view.setAccessibilityRole(.image)
        view.setAccessibilityLabel("页面签注")
        return view
    }
    func updateNSView(_ view: NoteView, context: Context) {
        view.page = page
        view.brush = desk.brush
        view.focus = desk.activeNote
        view.commit = { desk.applyNote($0, on: page.id) }
        view.select = { desk.activeNote = $0 }
        view.feedback = { desk.toast($0) }
        view.needsDisplay = true
        view.window?.invalidateCursorRects(for: view)
    }
}

final class NoteView: NSView {
    var page: Sheet? { didSet { if oldValue?.id != page?.id { finish() } } }
    var brush = NoteBrush()
    var focus: UUID?
    var commit: ((PageNote) -> Void)?
    var select: ((UUID?) -> Void)?
    var feedback: ((String) -> Void)?
    private var moving: PageNote?
    private var sample: PageNote?
    private var path = [CGPoint]()
    private var surface: NoteSurface { NoteSurface(size: bounds.size, crop: page?.crop ?? Sheet.full) }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: brush.kind == .move ? .openHand : .crosshair)
    }
    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext, var page else { return }
        if let sample {
            page.notes.removeAll { $0.id == sample.id }
            page.notes.append(sample)
        }
        page.drawNotes(ctx, in: bounds)
        if let id = sample?.id ?? focus, let note = page.notes.first(where: { $0.id == id }) {
            ctx.saveGState()
            ctx.setStrokeColor(NSColor.controlAccentColor.cgColor)
            ctx.setLineWidth(1.2)
            ctx.setLineDash(phase: 0, lengths: [4,2])
            for line in note.regions {
                ctx.stroke(note.displayBox(bounds,crop:page.crop,region:line).insetBy(dx:-3,dy:-3))
            }
            ctx.restoreGState()
        }
    }

    override func mouseDown(with event: NSEvent) {
        guard let page else { return }
        finish()
        let point = convert(event.locationInWindow, from: nil)
        path = [surface.normalize(point)]
        if brush.kind == .move || event.modifierFlags.contains(.option) {
            moving = page.notes.last { item in
                item.regions.contains { item.displayBox(bounds,crop:page.crop,region:$0).insetBy(dx:-5,dy:-5).contains(point) }
            }
            select?(moving?.id)
            if moving == nil { path.removeAll() }
        } else {
            sample = try? surface.make(brush: brush, points: path)
        }
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) { update(convert(event.locationInWindow, from: nil)) }

    private func update(_ point: CGPoint) {
        guard let start = path.first else { return }
        let current = surface.normalize(point)
        if let moving {
            sample = moving.moved(dx: current.x-start.x, dy: current.y-start.y)
        } else {
            if brush.kind == .ink { path.append(current) }
            else { path = [start, current] }
            sample = try? surface.make(brush: brush, points: path)
        }
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard !path.isEmpty else { return }
        update(convert(event.locationInWindow, from: nil))
        defer { finish() }
        if let sample { commit?(sample) }
        else if moving == nil {
            do {
                if try surface.make(brush: brush, points: path) == nil { feedback?("请在页面上拖动绘制") }
            } catch { feedback?(error.localizedDescription) }
        }
    }

    private func finish() {
        moving = nil
        sample = nil
        path = []
        needsDisplay = true
    }
}
