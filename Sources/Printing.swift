import PDFKit
import AppKit

@MainActor
enum Printing {
    static func operation(_ document: PDFDocument, tool: Tool) throws -> NSPrintOperation {
        guard tool.printable, document.allowsPrinting, let first = document.page(at:0),
              let info = NSPrintInfo.shared.copy() as? NSPrintInfo else { throw DeskError("此文档不能打印。") }
        let physical = tool == .cards || tool == .layout
        if physical {
            let size = PDFEngine.visibleSize(first)
            info.paperSize = size
            info.orientation = size.width > size.height ? .landscape : .portrait
            info.scalingFactor = 1
        }
        guard let task = document.printOperation(for:info,scalingMode:physical ? .pageScaleNone : .pageScaleDownToFit,
                                                 autoRotate:!physical) else { throw DeskError("无法打开打印面板。") }
        task.showsPrintPanel = true
        task.showsProgressPanel = true
        task.jobTitle = "File Toolkit"
        return task
    }
}
@MainActor extension Desk {
    func printDocument() {
        guard busy == nil, !home, tool?.printable == true else { return }
        window?.makeFirstResponder(nil)
        busy = "正在准备打印预览…"
        Task {
            defer { busy = nil }
            do {
                let task = try job()
                let scratch = try Scratch()
                defer { scratch.clean() }
                let location = try await background { try task.printProof(in:scratch) }
                guard let pdf = PDFDocument(url:location) else { throw DeskError("打印预览失败。") }
                let operation = try Printing.operation(pdf,tool:task.tool)
                busy = "打印预览"
                // Always present the system panel, keeping the staged copy alive
                // until the user chooses Print or Cancel.
                _ = operation.run()
            } catch is CancellationError { toast("已停止") }
            catch { self.error = error.localizedDescription }
        }
    }
}
