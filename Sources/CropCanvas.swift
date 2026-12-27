import AppKit
import SwiftUI

/// The input image is the whole page, including its rotation but before applying this crop.
struct CropCanvas: NSViewRepresentable {
    let image: NSImage
    @Binding var crop: CGRect
    var exitArea:(() -> Void)?
    var picture:PictureEdit?

    func makeNSView(context: Context) -> CropView {
        let view = CropView()
        view.setAccessibilityElement(true)
        view.setAccessibilityRole(.image)
        view.toolTip = "拖动边框调整，拖动选区移动。按住 Option 拖动可重新框选，双击恢复整页。"
        return view
    }

    func updateNSView(_ view: CropView, context: Context) {
        view.setAccessibilityLabel(exitArea == nil ? "裁剪区域":"提取选区")
        view.exitArea = exitArea
        view.picture = picture
        view.update(image: image, crop: crop) { crop = $0 }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: CropView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions(by: CGSize(width: 460, height: 500))
    }
}

/// A snapshot at mouse-down keeps drag deltas independent of redraws and binding updates.
/// Both the flipped view and the normalized coordinates have their origin at top left.
struct CropGeometry {
    static let full = CGRect(x: 0, y: 0, width: 1, height: 1)

    enum Part: Equatable {
        case draw, move
        case edge(x: Int, y: Int)  // -1 = leading edge, 1 = trailing edge, 0 = unchanged

        var cursor: NSCursor {
            switch self {
            case .draw: return .crosshair
            case .move: return .openHand
            case let .edge(x, y):
                if #available(macOS 15, *) {
                    let position: NSCursor.FrameResizePosition
                    switch (x, y) {
                    case (-1, -1): position = .topLeft
                    case (-1, 1): position = .bottomLeft
                    case (1, -1): position = .topRight
                    case (1, 1): position = .bottomRight
                    case (-1, 0): position = .left
                    case (1, 0): position = .right
                    case (0, -1): position = .top
                    default: position = .bottom
                    }
                    return .frameResize(position: position, directions: .all)
                }
                if x == 0 { return .resizeUpDown }
                return y == 0 ? .resizeLeftRight : .crosshair
            }
        }
    }

    let page: CGRect
    let crop: CGRect
    let selection: CGRect

    init?(size: CGSize, in bounds: CGRect, crop: CGRect) {
        let area = bounds.insetBy(dx: 12, dy: 12)
        guard size.width > 0, size.height > 0, !area.isEmpty else { return nil }
        let scale = min(area.width / size.width, area.height / size.height)
        let w = size.width * scale, h = size.height * scale
        page = CGRect(x: area.midX - w / 2, y: area.midY - h / 2, width: w, height: h)
        let valid = crop.intersection(Self.full)
        self.crop = valid.isEmpty ? Self.full : valid
        selection = CGRect(x: page.minX + self.crop.minX * w, y: page.minY + self.crop.minY * h,
                           width: self.crop.width * w, height: self.crop.height * h)
    }

    func hit(_ p: CGPoint, redraw: Bool = false) -> Part? {
        if redraw && page.contains(p) { return .draw }
        if selection.insetBy(dx: -8, dy: -8).contains(p) {
            func side(_ value: CGFloat, _ low: CGFloat, _ high: CGFloat) -> Int {
                let reach = min(8, (high - low) * 0.35)
                if value < low + reach { return -1 }
                if value > high - reach { return 1 }
                return 0
            }
            let x = side(p.x, selection.minX, selection.maxX)
            let y = side(p.y, selection.minY, selection.maxY)
            if x != 0 || y != 0 { return .edge(x: x, y: y) }
            return crop == Self.full ? .draw : .move
        }
        return page.contains(p) ? .draw : nil
    }

    func dragged(_ part: Part, from start: CGPoint, to end: CGPoint) -> CGRect {
        func axis(_ start: CGFloat, _ end: CGFloat, _ origin: CGFloat, _ length: CGFloat,
                  _ low: CGFloat, _ extent: CGFloat, _ edge: Int) -> (CGFloat, CGFloat) {
            let delta = (end - start) / length
            let minimum = min(14 / length, 0.10, extent)
            switch part {
            case .draw:
                let a = min(1, max(0, (start - origin) / length))
                let b = min(1, max(0, (end - origin) / length))
                let span = max(minimum, abs(a - b))
                let first = b < a ? a - span : a
                return (max(0, min(1 - span, first)), span)
            case .move:
                return (max(0, min(1 - extent, low + delta)), extent)
            case .edge:
                if edge < 0 {
                    let first = max(0, min(low + extent - minimum, low + delta))
                    return (first, low + extent - first)
                }
                if edge > 0 { return (low, min(1 - low, max(minimum, extent + delta))) }
                return (low, extent)
            }
        }
        var sides = (0, 0)
        if case let .edge(x, y) = part { sides = (x, y) }
        let x = axis(start.x, end.x, page.minX, page.width, crop.minX, crop.width, sides.0)
        let y = axis(start.y, end.y, page.minY, page.height, crop.minY, crop.height, sides.1)
        return CGRect(x: x.0, y: y.0, width: x.1, height: y.1)
    }
}

final class CropView: NSView {
    var exitArea:(() -> Void)?
    var picture:PictureEdit?
    private var image: NSImage?
    private var crop = CropGeometry.full
    private var onChange: ((CGRect) -> Void)?
    private var drag: (layout: CropGeometry, start: CGPoint, part: CropGeometry.Part)?
    private var tracking: NSTrackingArea?
    private let accent = NSColor(srgbRed: 83 / 255, green: 85 / 255, blue: 217 / 255, alpha: 1)

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    private var geometry: CropGeometry? {
        guard let image else { return nil }
        return CropGeometry(size: image.size, in: bounds, crop: crop)
    }

    func update(image: NSImage, crop: CGRect, onChange: @escaping (CGRect) -> Void) {
        if self.image !== image { drag = nil }
        self.image = image
        self.crop = crop
        self.onChange = onChange
        needsDisplay = true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.inVisibleRect, .activeInKeyWindow, .mouseMoved, .cursorUpdate],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func cursorUpdate(with event: NSEvent) {
        guard drag == nil else { return }
        let p = convert(event.locationInWindow, from: nil)
        let part = geometry?.hit(p, redraw: event.modifierFlags.contains(.option))
        (part?.cursor ?? .arrow).set()
    }

    override func mouseMoved(with event: NSEvent) { cursorUpdate(with: event) }

    private func apply(_ rect: CGRect) {
        guard crop != rect else { return }
        crop = rect
        needsDisplay = true
        onChange?(rect)
    }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        guard let layout = geometry, let part = layout.hit(p, redraw: event.modifierFlags.contains(.option)) else { return }
        window?.makeFirstResponder(self)
        if event.clickCount == 2 {
            apply(CropGeometry.full)
            return
        }
        drag = (layout, p, part)
        (part == .move ? NSCursor.closedHand : part.cursor).set()
    }

    override func mouseDragged(with event: NSEvent) {
        guard let drag else { return }
        let p = convert(event.locationInWindow, from: nil)
        if drag.part == .draw && hypot(p.x - drag.start.x, p.y - drag.start.y) < 3 { return }
        apply(drag.layout.dragged(drag.part, from: drag.start, to: p))
    }

    override func mouseUp(with event: NSEvent) {
        drag = nil
        needsDisplay = true
        cursorUpdate(with: event)
    }

    override func cancelOperation(_ sender: Any?) {
        guard let drag else { exitArea?(); return }
        self.drag = nil
        apply(drag.layout.crop)
        NSCursor.arrow.set()
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let image, let layout = geometry else { return }
        let page = layout.page, box = layout.selection
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowBlurRadius = 8
        shadow.shadowOffset = NSSize(width: 0, height: -2)
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.18)
        shadow.set()
        NSColor.white.setFill()
        page.fill()
        NSGraphicsContext.restoreGraphicsState()

        image.draw(in: page, from: .zero, operation: .sourceOver, fraction: 1,
                   respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high.rawValue])

        if let picture, let ctx = NSGraphicsContext.current?.cgContext {
            NSGraphicsContext.saveGraphicsState()
            ctx.clip(to:box)
            NSColor.white.setFill()
            box.fill()
            let tile:CGFloat = 10
            NSColor(srgbRed:0.90,green:0.91,blue:0.94,alpha:1).setFill()
            for row in 0...Int(box.height/tile) {
                for column in stride(from:row%2,through:Int(box.width/tile),by:2) {
                    CGRect(x:box.minX+CGFloat(column)*tile,y:box.minY+CGFloat(row)*tile,width:tile,height:tile).fill()
                }
            }
            ctx.translateBy(x:box.midX,y:box.midY)
            ctx.scaleBy(x:picture.flipX ? -1:1,y:picture.flipY ? -1:1)
            ctx.translateBy(x:-box.midX,y:-box.midY)
            image.draw(in:page,from:.zero,operation:.sourceOver,fraction:picture.opacity,
                       respectFlipped:true,hints:[.interpolation:NSImageInterpolation.high.rawValue])
            NSGraphicsContext.restoreGraphicsState()
        }

        let mask = NSBezierPath(rect: page)
        mask.appendRect(box)
        mask.windingRule = .evenOdd
        NSColor(srgbRed: 0.05, green: 0.06, blue: 0.14, alpha: 0.50).setFill()
        mask.fill()

        if drag != nil && min(box.width, box.height) > 52 {
            let grid = NSBezierPath()
            for position: CGFloat in [1 / 3, 2 / 3] {
                let x = box.minX + box.width * position, y = box.minY + box.height * position
                grid.move(to: CGPoint(x: x, y: box.minY))
                grid.line(to: CGPoint(x: x, y: box.maxY))
                grid.move(to: CGPoint(x: box.minX, y: y))
                grid.line(to: CGPoint(x: box.maxX, y: y))
            }
            grid.lineWidth = 1.5
            NSColor.white.withAlphaComponent(0.6).setStroke()
            grid.stroke()
            grid.lineWidth = 0.8
            accent.withAlphaComponent(0.55).setStroke()
            grid.stroke()
        }

        let outline = NSBezierPath(rect: box)
        NSColor.white.withAlphaComponent(0.8).setStroke()
        outline.lineWidth = 3
        outline.stroke()
        accent.setStroke()
        outline.lineWidth = 1.6
        outline.stroke()

        func handle(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) {
            let rect = CGRect(x: x - w / 2, y: y - h / 2, width: w, height: h)
            let path = NSBezierPath(roundedRect: rect, xRadius: 2.5, yRadius: 2.5)
            accent.setFill()
            path.fill()
            NSColor.white.setStroke()
            path.lineWidth = 1.5
            path.stroke()
        }
        for x in [box.minX, box.maxX] {
            for y in [box.minY, box.maxY] { handle(x, y, 10, 10) }
            if box.height >= 48 { handle(x, box.midY, 7, 20) }
        }
        if box.width >= 48 {
            for y in [box.minY, box.maxY] { handle(box.midX, y, 20, 7) }
        }
    }
}
