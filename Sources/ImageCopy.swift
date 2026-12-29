import AppKit

/// Capture the clipboard version on the click, before rendering starts.
@MainActor struct PendingImageCopy {
    let board: NSPasteboard
    private let before: Int
    init(_ board: NSPasteboard) {
        self.board = board
        before = board.changeCount
    }

    func publish(_ png: Data) throws -> Bool {
        guard board.changeCount == before else { return false }
        board.clearContents()
        guard board.setData(png, forType: .png) else { throw DeskError("拷贝失败，请另存为 PNG。") }
        return true
    }
}
