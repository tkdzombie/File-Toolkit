import AppKit

@MainActor
final class StatusDropView: NSView {
    private let desk: Desk
    private let onAccepted: () -> Void
    private var files: [URL] = []
    private var sequence: Int?

    init(desk: Desk, onAccepted: @escaping () -> Void) {
        self.desk = desk
        self.onAccepted = onAccepted
        super.init(frame: .zero)
        autoresizingMask = [.width, .height]
        registerForDraggedTypes([.fileURL])
        setAccessibilityElement(false)
    }
    required init?(coder: NSCoder) { nil }

    // Leave button clicks, control-clicks and menu tracking to NSStatusBarButton.
    override func hitTest(_ point: NSPoint) -> NSView? {
        if let event = NSApp?.currentEvent, [.leftMouseDown, .rightMouseDown, .otherMouseDown].contains(event.type) {
            return nil
        }
        return super.hitTest(point)
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        clear()
        guard desk.wheelReady, sender.draggingSourceOperationMask.contains(.copy) else { return [] }
        let input = WheelDropView.urls(sender.draggingPasteboard)
        guard !WheelLayout.actions(for: input).isEmpty else { return [] }
        files = input
        sequence = sender.draggingSequenceNumber
        (superview as? NSStatusBarButton)?.highlight(true)
        return .copy
    }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard sequence == sender.draggingSequenceNumber, desk.wheelReady,
              sender.draggingSourceOperationMask.contains(.copy) else { return [] }
        return .copy
    }
    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        draggingUpdated(sender) == .copy && files == WheelDropView.urls(sender.draggingPasteboard)
    }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        defer { clear() }
        guard prepareForDragOperation(sender), desk.receiveStatusFiles(files) else { return false }
        onAccepted()
        return true
    }
    override func draggingEnded(_ sender: NSDraggingInfo) { clear() }
    override func draggingExited(_ sender: NSDraggingInfo?) { clear() }
    private func clear() {
        files.removeAll()
        sequence = nil
        (superview as? NSStatusBarButton)?.highlight(false)
    }
}

extension Desk {
    func receiveStatusFiles(_ files: [URL]) -> Bool {
        let actions = WheelLayout.actions(for: files)
        guard let action = actions.first(where: { $0.format == .jpg }) ?? actions.first else { return false }
        return receiveWheel(files, tool: action.tool, format: action.format)
    }
}
