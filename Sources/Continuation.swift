import AppKit

/// A transfer includes the entire directory, whereas "Continue" opens only the
/// ordered files we wrote. Extra files must prevent the former, not the latter.
struct ExportReceipt {
    let dragTag = "local.filetoolkit.output." + UUID().uuidString.lowercased()
    let target: URL
    let files: [URL]
    private let stamps: [FileStamp]
    private let directory: FileStamp?
    let suggestions: [Tool]

    init?(output: URL, names:[String], tool:Tool, transferOnly: Bool = false) {
        let files = output.hasDirectoryPath ? names.map { output.appendingPathComponent($0) } : [output]
        guard let first = files.first else { return nil }
        let ext = first.pathExtension.lowercased()
        let stamps = files.compactMap { try? FileStamp($0) }
        guard stamps.count == files.count, stamps.allSatisfy(\.regular) else { return nil }
        self.target = output
        self.files = files
        self.stamps = stamps
        directory = output.hasDirectoryPath ? try? FileStamp(output) : nil
        if transferOnly || tool == .protect || !Tool.allExtensions.contains(ext) {
            suggestions = []
            return
        }
        let next: [Tool]
        if ext == "pdf" {
            let review:[Tool] = tool == .annotate || tool == .find ? [.highlights] : []
            next = review + [.compress,.edit,.mark,.protect,.annotate,.crop,.organize,.split,.docx,.raster,.text,.searchable,.layout,.extract]
        } else if files.allSatisfy({ Tool.pictures.contains($0.pathExtension.lowercased()) }) {
            next = [.photo,.resize,.cutout,.cards,.scan,.text,.docx,.longImage,.crop,.searchable]
        } else if TextInput.delimited.contains(ext) {
            next = [.xlsx,.sheetRows,.word,.mark,.protect]
        } else if files.allSatisfy({ OfficeParts.extensions.contains($0.pathExtension.lowercased()) }) {
            let arrange:[Tool]=files.allSatisfy({ $0.pathExtension.lowercased()==ext }) ? [.officeAssembly] : []
            let rows:[Tool]=files.allSatisfy({ $0.pathExtension.lowercased()=="xlsx" }) ? [.sheetRows]:[]
            next = [.word]+arrange+rows+[.officeSlim,.officeFormat,.extract,.organize,.raster,.mark,.protect,.text]
        } else if tool == .extract {
            next = []
        } else {
            next = [.word,.organize,.raster,.mark,.protect,.text]
        }
        suggestions = next.filter { $0 != tool || $0 == .officeAssembly || $0 == .sheetRows }
    }

    func validate() throws {
        for (file,expected) in zip(files,stamps) {
            try Task.checkCancellation()
            guard expected.sameContents(as:try FileStamp(file)) else {
                throw DeskError("“\(file.lastPathComponent)”已移动或修改，请重新拖入文件。")
            }
        }
    }

    func validateTransfer() throws {
        if target.hasDirectoryPath {
            guard let directory, directory.directory, directory.matches(try FileStamp(target)),
                  try Set(FileManager.default.contentsOfDirectory(atPath: target.path)) == Set(files.map(\.lastPathComponent)) else {
                throw DeskError("文件夹内容已变化，请在访达中核对后再发送。")
            }
        }
        try validate()
    }
}

extension Desk {
    func canShareResult(_ file: URL) -> Bool {
        guard busy == nil, result == file else { return false }
        do {
            guard let published, published.target == file else {
                throw DeskError("未能核对导出结果，请在访达中检查。")
            }
            try published.validateTransfer()
            return true
        } catch {
            self.error = error.localizedDescription
            return false
        }
    }

    func resultProvider(_ file:URL) -> NSItemProvider {
        guard canShareResult(file) else { return NSItemProvider() }
        let item = NSItemProvider(object:file as NSURL)
        if let receipt, result == file, receipt.target == file {
            // The public representation remains a normal file reference. This
            // short-lived private type identifies our own ordered batch.
            item.registerDataRepresentation(forTypeIdentifier:receipt.dragTag,visibility:.ownProcess) { reply in
                reply(Data(),nil)
                return nil
            }
        }
        return item
    }
    func isResultDrop(_ providers:[NSItemProvider]) -> Bool {
        guard providers.count == 1,let receipt,result == receipt.target else { return false }
        return providers[0].registeredTypeIdentifiers.contains(receipt.dragTag)
    }
    func copyResult(to board:NSPasteboard = .general) {
        guard busy == nil, let file = result else { return }
        guard let published, published.target == file else {
            error = "未能核对导出结果，请在访达中检查。"
            return
        }
        let before = board.changeCount
        busy = "正在核对文件…"
        hint = nil
        error = nil
        Task {
            defer { busy = nil }
            do {
                try await background { try published.validateTransfer() }
                guard result == file, self.published?.dragTag == published.dragTag else { return }
                guard board.changeCount == before else { toast("剪贴板已更新，未覆盖新内容"); return }
                board.clearContents()
                guard board.writeObjects([file as NSURL]) else { throw DeskError("无法拷贝文件，请直接拖出结果。") }
                toast(file.hasDirectoryPath ? "已拷贝文件夹" : "已拷贝文件")
            } catch is CancellationError { toast("已停止") }
            catch { self.error = error.localizedDescription }
        }
    }
    var followups: [Tool] { hasPendingEdits ? [] : receipt?.suggestions ?? [] }
    func continueWith(_ mode: Tool) {
        guard canReceive, !hasPendingEdits, busy == nil, let receipt, result == receipt.target else { return }
        let reassemble=(mode == .officeAssembly || mode == .sheetRows) && tool == mode
        load(receipt.files,as:mode,direct:automatic && !reassemble,continuation:receipt)
    }
}
