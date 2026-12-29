import SwiftUI
import AppKit

// Within the grid use the same coordinate space as the tool tiles. Crossing
// the window edge hands a real file reference to AppKit. Offer copies only.
@MainActor final class ResultDragSource: NSObject, NSDraggingSource {
    weak var anchor:NSView?
    private var dragging = false
    static func atEdge(position:CGPoint,in frame:CGRect) -> Bool {
        !frame.insetBy(dx:5,dy:5).contains(position)
    }
    func handoffIfNeeded(_ file:URL, validate: () -> Bool) -> Bool {
        if dragging {return true}
        guard let anchor, let window = anchor.window, let content = window.contentView,
              let event = NSApp.currentEvent, event.window === window, event.type == .leftMouseDragged,
              Self.atEdge(position:content.convert(event.locationInWindow,from:nil),in:content.bounds) else { return false }
        guard validate() else { return true }
        let p = anchor.convert(event.locationInWindow,from:nil)
        let item = NSDraggingItem(pasteboardWriter:file as NSURL)
        item.setDraggingFrame(CGRect(x:p.x-20,y:p.y-20,width:40,height:40),
                              contents:NSWorkspace.shared.icon(forFile:file.path))
        dragging = true
        anchor.beginDraggingSession(with:[item],event:event,source:self)
        return true
    }
    func draggingSession(_ session:NSDraggingSession,sourceOperationMaskFor context:NSDraggingContext) -> NSDragOperation {
        .copy
    }
    func draggingSession(_ session:NSDraggingSession,endedAt point:NSPoint,operation:NSDragOperation) {
        dragging = false
    }
}

struct ResultDragAnchor:NSViewRepresentable {
    let source:ResultDragSource
    func makeNSView(context:Context) -> NSView {
        let view = NSView(frame:.zero)
        source.anchor = view
        return view
    }
    func updateNSView(_ nsView:NSView,context:Context) {source.anchor = nsView}
}
