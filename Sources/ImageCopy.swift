import SwiftUI

extension Desk {
    var offersPageImage: Bool {
        guard let tool, let current, !current.isOfficePlaceholder,
              !overview, area == nil, selectedText == nil, !options.delivery.active else { return false }
        // Overlays for editing, cropping and redaction may cover sensitive
        // content in the base image. Never offer to copy that underlying page.
        return supportsArea || [.join, .layout, .cards, .longImage, .split, .mark, .visual].contains(tool)
    }

    private func copyRequest() -> RenderRequest? {
        guard offersPageImage, let tool, let current else { return nil }
        var request: RenderRequest
        if tool.paged {
            guard let proof = (try? job(editingDelivery: true))?.pagedPreview(focus: current.id, position: proofIndex)
            else { return nil }
            request = proof.request
        } else {
            request = PreviewArea.request(for: current, tool: tool, desk: self)
            if tool == .mark && request.mark == nil { return nil }
        }
        request.pixels = 2400
        return request
    }

    func copyPreviewImage(to board: NSPasteboard = .general) {
        guard busy == nil, proof == nil, copyingPage == nil, let request = copyRequest() else { return }
        let copy = PendingImageCopy(board)
        let renderer = Task.detached(priority: .userInitiated) {
            let image = try request.render()
            guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
                  let data = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])
            else { throw DeskError("无法复制本页图片") }
            try Task.checkCancellation()
            return data
        }
        copyingPage = Task { [weak self] in
            defer { if !Task.isCancelled { self?.copyingPage = nil } }
            do {
                let png = try await withTaskCancellationHandler {
                    try await renderer.value
                } onCancel: { renderer.cancel() }
                try Task.checkCancellation()
                guard let self, self.copyRequest() == request else { return }
                let copied = try copy.publish(png)
                self.toast(copied ? "已复制本页图片" : "剪贴板已更新，未覆盖新内容")
            } catch is CancellationError { return }
            catch { if !Task.isCancelled { self?.toast(error.localizedDescription) } }
        }
    }
}

struct CopyPageImageButton: View {
    @ObservedObject var desk: Desk
    var showShortcut = false
    var body: some View {
        if desk.offersPageImage {
            if desk.copyingPage != nil {
                ProgressView().controlSize(.small).frame(width: 26, height: 26)
            } else {
                IconButton("photo.on.rectangle", showShortcut ? "复制当前页为图片 ⇧⌘C" : "复制当前页为图片") {
                    desk.copyPreviewImage()
                }
            }
        }
    }
}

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
