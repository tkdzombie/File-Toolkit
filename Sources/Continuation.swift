import AppKit

/// Only the current successful export can be chained. Record its order at
/// publication, even when the public result is a folder with mixed filenames.
struct ExportReceipt {
    let dragTag = "local.filetoolkit.output." + UUID().uuidString.lowercased()
    let target: URL
    let files: [URL]
    private let stamps: [FileStamp]
    let suggestions: [Tool]

    init?(output: URL, names:[String], tool:Tool) {
        guard tool != .protect else { return nil }
        let files = output.hasDirectoryPath ? names.map { output.appendingPathComponent($0) } : [output]
        guard let first = files.first else { return nil }
        let ext = first.pathExtension.lowercased()
        guard Tool.allExtensions.contains(ext) else { return nil }
        let stamps = files.compactMap { try? FileStamp($0) }
        guard stamps.count == files.count, stamps.allSatisfy(\.regular) else { return nil }
        self.target = output
        self.files = files
        self.stamps = stamps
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
}

extension Desk {
    func resultProvider(_ file:URL) -> NSItemProvider {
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
        guard busy == nil, let file = result else {return}
        do {
            guard let stamp = try FileStamp(file),file.hasDirectoryPath ? stamp.directory : stamp.regular else {
                throw DeskError("结果已移动，请在访达中检查。")
            }
            try receipt?.validate()
            board.clearContents()
            guard board.writeObjects([file as NSURL]) else {throw DeskError("无法拷贝文件，请直接拖出结果。")}
            toast(file.hasDirectoryPath ? "已拷贝文件夹" : "已拷贝文件")
        } catch { self.error = error.localizedDescription }
    }
    var followups: [Tool] { hasPendingEdits ? [] : receipt?.suggestions ?? [] }
    func continueWith(_ mode: Tool) {
        guard canReceive, !hasPendingEdits, busy == nil, let receipt, result == receipt.target else { return }
        let reassemble=(mode == .officeAssembly || mode == .sheetRows) && tool == mode
        load(receipt.files,as:mode,direct:automatic && !reassemble,continuation:receipt)
    }
}
