import AppKit

/// Only invoked by explicit Paste commands. File references take priority over
/// thumbnails supplied alongside them. Keep large screenshots in their native format.
enum ClipboardInput {
    case files([URL])
    case image(Data, String)

    @MainActor init(_ board: NSPasteboard) throws {
        if let items = board.pasteboardItems, items.contains(where: { $0.types.contains(.fileURL) }) {
            let files = items.compactMap { $0.string(forType: .fileURL).flatMap(URL.init(string:)) }
            guard files.count == items.count, files.allSatisfy({ $0.isFileURL &&
                (($0.host ?? "").isEmpty || $0.host?.lowercased() == "localhost") }) else {
                throw DeskError("请复制本机的文件。")
            }
            self = .files(files)
        } else if let data = board.data(forType: .png), !data.isEmpty {
            self = .image(data, "png")
        } else if let data = board.data(forType: .tiff), !data.isEmpty {
            self = .image(data, "tiff")
        } else if let data = NSImage(pasteboard: board)?.tiffRepresentation, !data.isEmpty {
            self = .image(data, "tiff")
        } else {
            throw DeskError("请先复制截图或文件。")
        }
    }

    func materialize(in directory: URL) throws -> [URL] {
        switch self {
        case .files(let urls): return urls
        case let .image(data, ext):
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            let file = ExportJob.available(in: directory, name: "剪贴板." + ext)
            try data.write(to: file, options: .withoutOverwriting)
            return [file]
        }
    }
}
