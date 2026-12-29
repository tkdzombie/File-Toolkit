import AppKit
import SwiftUI

struct PreviewScroll {
    private var distance: CGFloat = 0
    private var taken = false
    private var last: TimeInterval?

    @MainActor mutating func apply(to desk: Desk, x: CGFloat, y: CGFloat, precise: Bool,
                                   phase: NSEvent.Phase, momentum: Bool, time: TimeInterval) -> Bool {
        guard desk.zoom == 1, !desk.home, !desk.overview, desk.busy == nil,
              desk.area == nil, desk.selectedText == nil else { return false }
        guard !momentum else { return true }
        if phase == .began || (phase.isEmpty && time - (last ?? 0) > 0.35) {
            distance = 0
            taken = false
        }
        last = time
        if phase == .ended || phase == .cancelled {
            distance = 0
            taken = false
            return false
        }
        guard abs(y) > abs(x) else { return false }
        if precise {
            guard !taken else { return true }
            if distance * y < 0 { distance = 0 }
            distance += y
            guard abs(distance) >= 36 else { return true }
            distance = 0
            taken = !phase.isEmpty
        }
        desk.turnPreview(by: y < 0 ? 1 : -1)
        return true
    }
}

// Coordinate with SwiftUI's zoomable scroll view without putting an input
// overlay over text selection, crop handles, or the document drop target.
struct PreviewScrollArea: NSViewRepresentable {
    let desk: Desk

    final class Area: NSView {
        weak var desk: Desk?
        private var monitor: Any?
        private var gesture = PreviewScroll()

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            detach()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                guard let self, let desk, let window, event.window === window, window.attachedSheet == nil,
                      !isHiddenOrHasHiddenAncestor, NSEvent.pressedMouseButtons == 0,
                      event.modifierFlags.intersection([.option,.command,.shift,.control]).isEmpty,
                      // Unclipped AppKit views can report a visibleRect as
                      // large as the window, including its toolbar and footer.
                      bounds.intersection(visibleRect).contains(convert(event.locationInWindow, from: nil))
                else { return event }
                let used = gesture.apply(to: desk, x: event.scrollingDeltaX, y: event.scrollingDeltaY,
                                         precise: event.hasPreciseScrollingDeltas, phase: event.phase,
                                         momentum: !event.momentumPhase.isEmpty, time: event.timestamp)
                return used ? nil : event
            }
        }
        func detach() {
            if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
        }
    }

    func makeNSView(context: Context) -> Area { Area() }
    func updateNSView(_ view: Area, context: Context) { view.desk = desk }
    static func dismantleNSView(_ view: Area, coordinator: ()) { view.detach() }
}
