import Foundation
import Darwin

/// A URL may point to a different file between two calls, including within one export.
struct FileStamp: Equatable {
    let device: dev_t
    let inode: ino_t
    let kind: mode_t
    let size: off_t
    let seconds: Int
    let nanos: Int
    let changed: Int
    let changedNanos: Int

    init?(_ url: URL) throws {
        guard url.isFileURL else { throw DeskError("请选择本机的文件或文件夹。") }
        var info = stat()
        if lstat(url.path, &info) == -1 {
            if errno == ENOENT { return nil }
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        device = info.st_dev
        inode = info.st_ino
        kind = info.st_mode & S_IFMT
        size = info.st_size
        seconds = info.st_mtimespec.tv_sec
        nanos = info.st_mtimespec.tv_nsec
        changed = info.st_ctimespec.tv_sec
        changedNanos = info.st_ctimespec.tv_nsec
    }
    func matches(_ other: FileStamp?) -> Bool { device == other?.device && inode == other?.inode }
    /// Finder and Launch Services update last-used xattrs after opening a file.
    /// That changes st_ctime, even if the contents and modification time stay put.
    func sameContents(as other: FileStamp?) -> Bool {
        matches(other) && other?.kind == kind && other?.size == size &&
        other?.seconds == seconds && other?.nanos == nanos
    }
    var regular: Bool { kind == S_IFREG }
    var directory: Bool { kind == S_IFDIR }
}

/// Capture the exact file (or its absence) when the user accepts the save panel.
/// Table recognition and other asynchronous preparation can take minutes.
struct ExportSelection {
    let target: URL
    let folder: Bool
    let folderName: String?
    private let parent: URL
    private let directory: FileStamp
    fileprivate let existing: FileStamp?

    init(_ destination: URL, folder: Bool, replace: Bool, folderName: String? = nil) throws {
        target = destination
        self.folder = folder
        self.folderName = folderName
        parent = folder ? destination : destination.deletingLastPathComponent()
        guard let dir = try FileStamp(parent), dir.directory else { throw DeskError("请选择可写入的文件夹。") }
        directory = dir
        existing = folder ? nil : try FileStamp(destination)
        if let existing {
            guard existing.regular else { throw DeskError("不能用文件替换文件夹或链接。请另选文件名。") }
            guard replace else { throw DeskError("同名文件已存在，请另选文件名。") }
        }
    }

    fileprivate func verify(_ file: URL?) throws {
        guard try directory.matches(FileStamp(parent)), try file.flatMap({ try FileStamp($0) }) == existing else {
            throw DeskError("导出期间保存位置或同名文件发生变化。请重新导出。")
        }
    }
}

struct ExportDestination {
    private let selection: ExportSelection

    init(_ destination: URL, folder: Bool, replace: Bool, inputs: Set<URL>) throws {
        try self.init(ExportSelection(destination, folder: folder, replace: replace), inputs: inputs)
    }

    init(_ selection: ExportSelection, inputs: Set<URL>) throws {
        self.selection = selection
        try selection.verify(selection.folder ? nil : selection.target)
        if let existing = selection.existing {
            for file in inputs where existing.matches(try FileStamp(file.resolvingSymlinksInPath())) {
                throw DeskError("请另取文件名，保留导入的原件。")
            }
        }
    }

    func publish(_ file: URL, folderName: String) throws -> URL {
        let url = selection.folder ? ExportJob.available(in: selection.target, name: selection.folderName ?? folderName) : selection.target
        try selection.verify(url)
        try Task.checkCancellation()
        if selection.existing != nil {
            _ = try FileManager.default.replaceItemAt(url, withItemAt: file)
        } else if renamex_np(file.path, url.path, UInt32(RENAME_EXCL)) != 0 {
            let code = errno
            if code == ENOTSUP || code == EINVAL || code == EXDEV {
                // External volumes may not implement macOS's exclusive rename.
                try FileManager.default.moveItem(at: file, to: url)
            } else { throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO) }
        }
        return selection.folder ? URL(fileURLWithPath: url.path, isDirectory: true) : url
    }
}

struct InputSnapshot {
    private let files: [URL: FileStamp]
    init(_ pages: [Sheet]) throws {
        var stamps = [URL: FileStamp]()
        for sheet in pages {
            if let (origin, converted) = sheet.convertedFrom {
                if stamps[origin] == nil { stamps[origin] = try FileStamp(origin) }
                guard converted.sameContents(as: stamps[origin]) else {
                    throw DeskError("“\(origin.lastPathComponent)”在转换后发生变化，请重新导入。")
                }
            }
            if stamps[sheet.source] == nil {
                guard let stamp = try FileStamp(sheet.source), stamp.regular else {
                    throw DeskError("源文件已移动或无法读取，请重新导入。")
                }
                stamps[sheet.source] = stamp
            }
            if let loaded = sheet.revision, !loaded.sameContents(as: stamps[sheet.source]) {
                throw DeskError("导入后源文件已改变，请重新导入。")
            }
        }
        files = stamps
    }
    func validate() throws {
        for (url, expected) in files where try !expected.sameContents(as: FileStamp(url)) {
            throw DeskError("处理期间源文件发生变化，请重新导入。")
        }
    }
}
