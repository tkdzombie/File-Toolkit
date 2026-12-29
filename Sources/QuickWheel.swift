import AppKit
import SwiftUI

enum WheelMode: String, CaseIterable, Identifiable {
    case pause, option, menuOnly, off
    var id: Self { self }
    var monitorsFinder: Bool { self == .pause || self == .option }
    var title: String {
        switch self {
        case .pause: return "原地按住半秒再拖"
        case .option: return "仅按 ⌥ 拖动"
        case .menuOnly: return "仅保留菜单栏"
        case .off: return "关闭快捷盘"
        }
    }
}

struct WheelAction: Equatable {
    let tool: Tool
    var format: PictureFormat? = nil
    var title: String {
        if let format { return "转 " + format.rawValue }
        return tool == .photo ? "转 PDF" : tool.title
    }
    var symbol: String {
        format == .png ? "photo.on.rectangle" : tool.symbol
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
        actions(for: files).map(\.tool)
    }
    static func actions(for files: [URL]) -> [WheelAction] {
        let types = Set(files.map { $0.pathExtension.lowercased() })
        guard !files.isEmpty, files.count <= 200, files.allSatisfy({ $0.isFileURL && !$0.hasDirectoryPath &&
            (($0.host ?? "").isEmpty || $0.host?.lowercased() == "localhost") }),
            types.isSubset(of: Tool.allExtensions) else { return [] }
        let primary: [Tool]
        if types == ["svg"] {
            return [.init(tool: .photo), .init(tool: .raster, format: .jpg), .init(tool: .raster, format: .png),
                    .init(tool: .resize), .init(tool: .join), .init(tool: .longImage), .init(tool: .cutout), .init(tool: .text)]
        }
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
        return Array(primary.filter { types.isSubset(of: $0.inputTypes) }.prefix(8)).map { WheelAction(tool: $0) }
    }
}

// Only the original press can arm a mouse-only shortcut. Once the pointer
// leaves the source too early, a folder's spring-loaded hover always wins.
struct WheelGesture {
    static let hold: TimeInterval = 0.48
    private static let liftRadius: CGFloat = 56
    let start: CGPoint
    let since: TimeInterval
    private var lastSample: TimeInterval
    private var heldAtSource = false
    private(set) var finished = false

    init(at point: CGPoint, time: TimeInterval) {
        start = point
        since = time
        lastSample = time
    }
    func canPresent(at point: CGPoint, mode: WheelMode) -> Bool {
        mode == .option || (mode == .pause && hypot(point.x - start.x, point.y - start.y) <= Self.liftRadius)
    }
    mutating func trigger(at point: CGPoint, time: TimeInterval, mode: WheelMode,
                          option: Bool, otherModifier: Bool = false) -> Bool {
        guard !finished, mode.monitorsFinder else { return false }
        guard !otherModifier, mode != .pause || !option else {
            finished = true
            return false
        }
        let distance = hypot(point.x - start.x, point.y - start.y)
        if mode == .pause {
            guard time - lastSample <= 0.16, distance <= Self.liftRadius else { finished = true; return false }
            lastSample = time
            if distance <= 5 {
                // Require a stationary sample, not just a long gap between two events.
                if time - since >= Self.hold { heldAtSource = true }
                return false
            }
            guard heldAtSource else { finished = true; return false }
        } else if !option { return false }
        guard distance >= 8 else { return false }
        finished = true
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

// A non-activating drop destination. Only a validated native drop can start a job.
@MainActor
final class WheelDropView: NSView {
    private let desk: Desk
    private let dismiss: () -> Void
    private let onAccepted: () -> Void
    private(set) var files: [URL] = []
    private var actions: [WheelAction] = []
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
        guard let items = board.pasteboardItems, !items.isEmpty, items.count <= 200 else { return [] }
        let files = items.compactMap { item in
            item.string(forType: .fileURL).flatMap { URL(string: $0) }
        }
        return files.count == items.count ? files : []
    }
    func configure(_ urls: [URL], at point: CGPoint, actions prepared: [WheelAction]? = nil) {
        files = urls
        actions = prepared ?? WheelLayout.actions(for: urls)
        lastDragUpdate = nil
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
        let next = armed ? WheelLayout.index(at: point, count: actions.count) : nil
        if selected != next { selected = next; needsDisplay = true }
    }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard sender.draggingSourceOperationMask.contains(.copy), desk.wheelReady else { dismiss(); return [] }
        let urls = Self.urls(sender.draggingPasteboard)
        let point = convert(sender.draggingLocation, from: nil)
        if urls != files || origin == nil { configure(urls, at: point) }
        guard !actions.isEmpty else { dismiss(); return [] }
        lastDragUpdate = ProcessInfo.processInfo.systemUptime
        window?.hasShadow = true
        updateSelection(point)
        return selected == nil ? [] : .copy
    }
    override func wantsPeriodicDraggingUpdates() -> Bool { true }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard !actions.isEmpty, !accepted, desk.wheelReady, sender.draggingSourceOperationMask.contains(.copy) else { return [] }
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
        let action = actions[selected]
        accepted = desk.receiveWheel(files, tool: action.tool, format: action.format)
        if accepted { onAccepted() }
        return accepted
    }

    override func draw(_ dirtyRect: NSRect) {
        guard !actions.isEmpty else { return }
        let radius = WheelLayout.radius
        let center = CGPoint(x: radius, y: radius)
        let step = 360 / CGFloat(actions.count)
        NSColor(Color.paperBG).setFill()
        NSBezierPath(ovalIn: bounds.insetBy(dx: 1, dy: 1)).fill()
        func label(_ text: String, _ p: CGPoint, _ size: CGFloat, _ color: NSColor, _ weight: NSFont.Weight) {
            let s = NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: size, weight: weight),
                                                                  .foregroundColor: color])
            s.draw(at: CGPoint(x: round(p.x - s.size().width / 2), y: round(p.y - s.size().height / 2)))
        }
        for (i, action) in actions.enumerated() {
            let tool = action.tool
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
            if let icon = NSImage(systemSymbolName: action.symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 20, weight: .medium))?
                .withSymbolConfiguration(.init(paletteColors: [active ? .white : color])) {
                icon.draw(at: CGPoint(x: round(x - icon.size.width / 2), y: round(y + 10 - icon.size.height / 2)),
                          from: .zero, operation: .sourceOver, fraction: 1)
            }
            label(action.title, CGPoint(x: x, y: y - 15), 13,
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
            title = actions[selected].title
            detail = "松开预览"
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
    private var pendingSince: TimeInterval?
    private var sourceConfirmed = false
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
        guard mode.monitorsFinder else { return }
        monitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            self?.begin(event)
        }
    }
    private var finderActive: Bool {
        NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.finder"
    }
    private func begin(_ event: NSEvent) {
        stop()
        guard desk.wheelReady, event.clickCount == 1,
              event.modifierFlags.intersection([.control, .command, .shift]).isEmpty,
              mode != .pause || !event.modifierFlags.contains(.option) else { return }
        let pressTime = ProcessInfo.processInfo.systemUptime
        lifetime = WheelLifetime(pressTime: pressTime)
        gesture = WheelGesture(at: NSEvent.mouseLocation, time: pressTime)
        sourceConfirmed = finderActive
        // An Option drag can start before a click on the desktop activates Finder.
        if mode == .option { previousDrag = NSPasteboard(name: .drag).changeCount }
        let tick = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.sample() }
        }
        timer = tick
        RunLoop.main.add(tick, forMode: .common)
    }
    private func sample() {
        let now = ProcessInfo.processInfo.systemUptime
        let pressed = NSEvent.pressedMouseButtons & 1 != 0
        let point = NSEvent.mouseLocation
        if let panel {
            let flags = NSEvent.modifierFlags
            if !flags.intersection([.command, .control, .shift]).isEmpty ||
                (mode == .pause && flags.contains(.option)) { stop(); return }
            let update = (panel.contentView as? WheelDropView)?.lastDragUpdate
            if lifetime.step(now: now, pressed: pressed, point: point, panelFrame: panel.frame,
                             lastDragUpdate: update, finderFrontmost: true) == .stop || !desk.wheelReady {
                stop()
            }
            return
        }
        guard pressed else { stop(); return }
        let flags = NSEvent.modifierFlags
        let option = flags.contains(.option)
        let reserved = !flags.intersection([.command, .control, .shift]).isEmpty
        if pendingSince != nil && (reserved || (mode == .pause && option)) { stop(); return }
        if !sourceConfirmed {
            // Finder can come to the front shortly after a click on the desktop.
            if now - lifetime.pressTime < 0.10 { return }
            guard finderActive else { stop(); return }
            sourceConfirmed = true
        }
        if pendingSince == nil {
            let trigger = gesture?.trigger(at: point, time: now, mode: mode, option: option, otherModifier: reserved) == true
            if !trigger && gesture?.finished != false { stop(); return }
            if previousDrag == nil && now - lifetime.pressTime >= 0.32 {
                previousDrag = NSPasteboard(name: .drag).changeCount
            }
            guard trigger else { return }
            pendingSince = now
        }
        guard let pendingSince, now - pendingSince < 0.20, gesture?.canPresent(at: point, mode: mode) == true,
              desk.wheelReady, finderActive,
              let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }),
              screen.visibleFrame.contains(point) else { stop(); return }
        // Never put a transparent drop destination above a regular drag, a
        // selection marquee, or an old drag pasteboard.
        let board = NSPasteboard(name: .drag)
        guard let previousDrag, board.changeCount != previousDrag,
              board.availableType(from: [.fileURL]) != nil else { return }
        let urls = WheelDropView.urls(board)
        let actions = WheelLayout.actions(for: urls)
        guard !actions.isEmpty else { stop(); return }
        let frame = WheelLayout.frame(at: point, in: screen.visibleFrame)
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.level = .floating
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.hasShadow = true
        panel.backgroundColor = NSColor.black.withAlphaComponent(0.01)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.animationBehavior = .none
        let target = WheelDropView(desk: desk, onAccepted: onAccepted) { [weak self, weak panel] in
            DispatchQueue.main.async {
                if let self, self.panel === panel { self.stop() }
            }
        }
        panel.contentView = target
        target.configure(urls, at: CGPoint(x: point.x - frame.minX, y: point.y - frame.minY), actions: actions)
        self.panel = panel
        panel.orderFrontRegardless()
    }
    private func stop() {
        timer?.invalidate()
        timer = nil
        gesture = nil
        previousDrag = nil
        pendingSince = nil
        sourceConfirmed = false
        let old = panel
        panel = nil
        old?.orderOut(nil)
    }
}
