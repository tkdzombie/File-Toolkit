import AppKit
import SwiftUI

enum WheelMode: String, CaseIterable, Identifiable {
    case pause, option, off
    var id: Self { self }
    var title: String {
        switch self {
        case .pause: return "拖住停留或按 ⌥"
        case .option: return "仅按 ⌥ 拖动"
        case .off: return "关闭快捷盘"
        }
    }
}

// All geometry uses AppKit's upward-positive coordinates. Index zero is north.
struct WheelLayout {
    static let radius: CGFloat = 164
    static let centerRadius: CGFloat = 59
    static let size = CGSize(width: radius * 2, height: radius * 2)
    static func frame(at point: CGPoint, in screen: CGRect) -> CGRect {
        let x = min(max(point.x, screen.minX + radius), screen.maxX - radius)
        let y = min(max(point.y, screen.minY + radius), screen.maxY - radius)
        return CGRect(origin: CGPoint(x: x - radius, y: y - radius), size: size)
    }
    static func index(at point: CGPoint, count: Int) -> Int? {
        let dx = point.x - radius, dy = point.y - radius
        let distance = hypot(dx, dy)
        guard count > 0, distance >= centerRadius, distance <= radius else { return nil }
        let sector = 2 * CGFloat.pi / CGFloat(count)
        return (Int(floor(atan2(dx, dy) / sector + 0.5)) + count) % count
    }

    static func options(for files: [URL]) -> [Tool] {
        let types = Set(files.map { $0.pathExtension.lowercased() })
        guard !files.isEmpty, files.allSatisfy({ $0.isFileURL && !$0.hasDirectoryPath &&
            (($0.host ?? "").isEmpty || $0.host?.lowercased() == "localhost") }),
            types.isSubset(of: Tool.allExtensions) else { return [] }
        let primary: [Tool]
        if types == ["pdf"] {
            primary = [files.count > 1 ? .organize : .docx, .compress, .crop, .join,
                       .split, .raster, .text, files.count > 1 ? .docx : .edit]
        } else if types.isSubset(of: Tool.pictures) {
            primary = [.photo, .text, .scan, .resize, .cutout, .xlsx, .longImage, .cards]
        } else if types.isSubset(of: Tool.documents) {
            var tools: [Tool] = [.word]
            if types.isSubset(of: RowBook.types) { tools.append(.sheetRows) }
            if types.count == 1 { tools.append(.officeAssembly) }
            primary = tools + [.compress, .extract, .officeFormat, .raster, .text, .organize, .mark, .layout]
        } else {
            primary = [.organize, .compress, .crop, .join, .longImage, .raster, .text, .layout]
        }
        return Array(primary.filter { types.isSubset(of: $0.inputTypes) }.prefix(8))
    }
}

struct WheelGesture {
    let start: CGPoint
    private var anchor: CGPoint
    private var since: TimeInterval
    private var moved = false
    private var fired = false
    init(at point: CGPoint, time: TimeInterval) {
        start = point
        anchor = point
        since = time
    }
    mutating func trigger(at point: CGPoint, time: TimeInterval, mode: WheelMode, option: Bool) -> Bool {
        guard !fired, mode != .off else { return false }
        let distance = hypot(point.x - start.x, point.y - start.y)
        let paused = time - since >= 0.48
        let heldBeforeDrag = !moved && paused
        if distance >= 4 { moved = true }
        if hypot(point.x - anchor.x, point.y - anchor.y) > 6 {
            anchor = point
            since = time
        }
        guard moved, option || (mode == .pause && (heldBeforeDrag || time - since >= 0.48)) else { return false }
        fired = true
        return true
    }
}

// Finder is the source, not necessarily the frontmost app after AppKit
// has made our panel a drag destination.
struct WheelLifetime {
    enum Step { case wait, checkGesture, stop }
    let pressTime: TimeInterval
    private var releaseTime: TimeInterval?

    init(pressTime: TimeInterval) { self.pressTime = pressTime }

    mutating func step(now: TimeInterval, pressed: Bool, point: CGPoint, panelFrame: CGRect?,
                       lastDragUpdate: TimeInterval?, finderFrontmost: @autoclosure () -> Bool) -> Step {
        guard let panelFrame else {
            guard pressed else { return .stop }
            if finderFrontmost() { return .checkGesture }
            return now - pressTime > 0.2 ? .stop : .wait
        }
        guard panelFrame.contains(point) else { return .stop }
        // Trackpad drags may continue even when the physical button reads up.
        // Native updates are delivered while hovering over a valid destination.
        if pressed || lastDragUpdate.map({ now - $0 < 0.25 }) == true {
            releaseTime = nil
            return .wait
        }
        // Give the native drop a chance to complete if mouse-up arrived first.
        if let releaseTime, now - releaseTime > 0.22 { return .stop }
        if releaseTime == nil { releaseTime = now }
        return .wait
    }
}

extension Desk {
    var wheelReady: Bool {
        home && canReceive && window?.attachedSheet == nil && !hasPendingEdits
    }
    @discardableResult
    func receiveWheel(_ files: [URL], tool: Tool) -> Bool {
        guard wheelReady, WheelLayout.options(for: files).contains(tool) else { return false }
        receive(files, as: tool)
        return true
    }
}

// A non-activating drop destination. Only a validated native drop can start a job.
@MainActor
final class WheelDropView: NSView {
    private let desk: Desk
    private let dismiss: () -> Void
    private let onAccepted: () -> Void
    private(set) var files: [URL] = []
    private(set) var tools: [Tool] = []
    private(set) var selected: Int?
    private(set) var lastDragUpdate: TimeInterval?
    private var origin: CGPoint?
    private var armed = false
    private var accepted = false
    init(desk: Desk, onAccepted: @escaping () -> Void = {}, dismiss: @escaping () -> Void) {
        self.desk = desk
        self.onAccepted = onAccepted
        self.dismiss = dismiss
        super.init(frame: CGRect(origin: .zero, size: WheelLayout.size))
        registerForDraggedTypes([.fileURL])
    }
    required init?(coder: NSCoder) { nil }
    static func urls(_ board: NSPasteboard) -> [URL] {
        guard let items = board.pasteboardItems, !items.isEmpty else { return [] }
        let files = items.compactMap { item in
            item.string(forType: .fileURL).flatMap { URL(string: $0) }
        }
        return files.count == items.count ? files : []
    }
    func configure(_ urls: [URL], at point: CGPoint) {
        files = urls
        tools = WheelLayout.options(for: urls)
        selected = nil
        origin = point
        armed = false
        accepted = false
        needsDisplay = true
    }
    func updateSelection(_ point: CGPoint) {
        guard let origin else { return }
        // Clamping near the screen edges must never select a command on reveal.
        if hypot(origin.x - point.x, origin.y - point.y) >= 14 { armed = true }
        let next = armed ? WheelLayout.index(at: point, count: tools.count) : nil
        if selected != next { selected = next; needsDisplay = true }
    }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard sender.draggingSourceOperationMask.contains(.copy), desk.wheelReady else { dismiss(); return [] }
        let urls = Self.urls(sender.draggingPasteboard)
        let point = convert(sender.draggingLocation, from: nil)
        if urls != files || origin == nil { configure(urls, at: point) }
        guard !tools.isEmpty else { dismiss(); return [] }
        lastDragUpdate = ProcessInfo.processInfo.systemUptime
        window?.hasShadow = true
        updateSelection(point)
        return selected == nil ? [] : .copy
    }
    override func wantsPeriodicDraggingUpdates() -> Bool { true }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard !tools.isEmpty, !accepted, desk.wheelReady, sender.draggingSourceOperationMask.contains(.copy) else { return [] }
        lastDragUpdate = ProcessInfo.processInfo.systemUptime
        updateSelection(convert(sender.draggingLocation, from: nil))
        return selected == nil ? [] : .copy
    }
    override func draggingExited(_ sender: NSDraggingInfo?) {
        // A window reorder can issue an exit followed by re-entry without
        // pointer movement. FinderWheel checks the actual screen bounds.
        lastDragUpdate = nil
    }
    override func draggingEnded(_ sender: NSDraggingInfo) { dismiss() }
    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        !draggingUpdated(sender).isEmpty && selected != nil
    }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        defer { dismiss() }
        guard prepareForDragOperation(sender), let selected, Self.urls(sender.draggingPasteboard) == files else { return false }
        accepted = desk.receiveWheel(files, tool: tools[selected])
        if accepted { onAccepted() }
        return accepted
    }

    override func draw(_ dirtyRect: NSRect) {
        guard !tools.isEmpty else { return }
        let radius = WheelLayout.radius
        let center = CGPoint(x: radius, y: radius)
        let step = 360 / CGFloat(tools.count)
        NSColor(Color.paperBG).setFill()
        NSBezierPath(ovalIn: bounds.insetBy(dx: 1, dy: 1)).fill()
        func label(_ text: String, _ p: CGPoint, _ size: CGFloat, _ color: NSColor, _ weight: NSFont.Weight) {
            let s = NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: size, weight: weight),
                                                                  .foregroundColor: color])
            s.draw(at: CGPoint(x: round(p.x - s.size().width / 2), y: round(p.y - s.size().height / 2)))
        }
        for (i, tool) in tools.enumerated() {
            let angle = 90 - CGFloat(i) * step
            let slice = NSBezierPath()
            slice.move(to: center)
            slice.appendArc(withCenter: center, radius: radius - 3, startAngle: angle - step/2 + 0.45,
                            endAngle: angle + step/2 - 0.45)
            slice.close()
            let active = selected == i
            let color = NSColor(tool.color)
            (active ? NSColor(Color.brand) : color.withAlphaComponent(0.06)).setFill()
            slice.fill()
            let x = radius + 114 * cos(angle * .pi / 180)
            let y = radius + 114 * sin(angle * .pi / 180)
            if let icon = NSImage(systemSymbolName: tool.symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 20, weight: .medium))?
                .withSymbolConfiguration(.init(paletteColors: [active ? .white : color])) {
                icon.draw(at: CGPoint(x: round(x - icon.size.width / 2), y: round(y + 10 - icon.size.height / 2)),
                          from: .zero, operation: .sourceOver, fraction: 1)
            }
            label(tool == .photo ? "转 PDF" : tool.title, CGPoint(x: x, y: y - 15), 13,
                  active ? .white : NSColor(Color.ink), .semibold)
        }
        let inner = NSBezierPath(ovalIn: bounds.insetBy(dx: radius - WheelLayout.centerRadius, dy: radius - WheelLayout.centerRadius))
        NSColor(Color.paperBG).setFill()
        inner.fill()
        NSColor(Color.line).setStroke()
        inner.stroke()
        let title: String
        let detail: String
        if let selected {
            let tool = tools[selected]
            let direct = desk.automatic && (Tool.shouldRun(tool, files: files) ||
                (desk.presets[Tool.resolved(tool, files: files)] != nil && !(tool == .organize && files.count == 1)))
            title = tool.title
            detail = direct ? "松开导出" : "松开预览"
        } else {
            title = "\(files.count) 个文件"
            detail = armed ? "松开取消" : "拖向工具"
        }
        label(title, CGPoint(x: radius, y: radius + 11), 15, NSColor(Color.ink), .bold)
        label(detail, CGPoint(x: radius, y: radius - 12), 12, NSColor(Color.dim), .medium)
    }
}


// Sample only while the mouse is held. A Finder drag may take over the
// original event stream, so mouse-up is also checked independently.
@MainActor
final class FinderWheel {
    private let desk: Desk
    private var monitor: Any?
    private var timer: Timer?
    private var gesture: WheelGesture?
    private var panel: NSPanel?
    private var lifetime = WheelLifetime(pressTime: 0)
    private var previousDrag: Int?
    private var mode: WheelMode = .off
    private let onAccepted: () -> Void
    init(desk: Desk, onAccepted: @escaping () -> Void) {
        self.desk = desk
        self.onAccepted = onAccepted
    }

    func apply(_ mode: WheelMode) {
        self.mode = mode
        stop()
        if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
        guard mode != .off else { return }
        monitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] _ in
            self?.begin()
        }
    }
    private func begin() {
        stop()
        guard desk.wheelReady else { return }
        let pressTime = ProcessInfo.processInfo.systemUptime
        lifetime = WheelLifetime(pressTime: pressTime)
        gesture = WheelGesture(at: NSEvent.mouseLocation, time: pressTime)
        if NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.finder" {
            previousDrag = NSPasteboard(name: .drag).changeCount
        }
        let tick = Timer(timeInterval: 1.0 / 35, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.sample() }
        }
        timer = tick
        RunLoop.main.add(tick, forMode: .common)
    }
    private func sample() {
        let now = ProcessInfo.processInfo.systemUptime
        guard desk.wheelReady else { stop(); return }
        let point = NSEvent.mouseLocation
        let targetUpdate = (panel?.contentView as? WheelDropView)?.lastDragUpdate
        switch lifetime.step(now: now, pressed: NSEvent.pressedMouseButtons & 1 != 0,
                             point: point, panelFrame: panel?.frame, lastDragUpdate: targetUpdate,
                             finderFrontmost: NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.finder") {
        case .stop: stop(); return
        case .wait: return
        case .checkGesture: break
        }
        guard gesture?.trigger(at: point, time: now, mode: mode, option: NSEvent.modifierFlags.contains(.option)) == true,
              let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }),
              screen.visibleFrame.contains(point) else { return }
        let frame = WheelLayout.frame(at: point, in: screen.visibleFrame)
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.level = .floating
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.hasShadow = false
        panel.backgroundColor = NSColor.black.withAlphaComponent(0.01)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.animationBehavior = .none
        let target = WheelDropView(desk: desk, onAccepted: onAccepted) { [weak self, weak panel] in
            DispatchQueue.main.async {
                if let self, self.panel === panel { self.stop() }
            }
        }
        panel.contentView = target
        // The cursor can be stationary until long after the panel appears.
        // Preview only a fresh drag, never the general clipboard or a previous drag.
        // When unavailable, AppKit supplies the URLs in draggingEntered.
        let board = NSPasteboard(name: .drag)
        if let previousDrag, board.changeCount != previousDrag,
           board.availableType(from: [.fileURL]) != nil {
            let urls = WheelDropView.urls(board)
            if !urls.isEmpty {
                guard !WheelLayout.options(for: urls).isEmpty else { return }
                target.configure(urls, at: CGPoint(x: point.x - frame.minX, y: point.y - frame.minY))
                panel.hasShadow = true
            }
        }
        self.panel = panel
        panel.orderFrontRegardless()
    }
    private func stop() {
        timer?.invalidate()
        timer = nil
        gesture = nil
        previousDrag = nil
        let old = panel
        panel = nil
        old?.orderOut(nil)
    }
}
