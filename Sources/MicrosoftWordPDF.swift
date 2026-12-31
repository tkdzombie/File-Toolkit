import AppKit
import CoreGraphics

enum WordPDFEngine: String {
    case microsoft = "Microsoft Word"
    case libreOffice = "LibreOffice"

    static let key = "wordPDFEngine"
    static var preferred: Self {
        if let saved = UserDefaults.standard.string(forKey:key), let choice = Self(rawValue:saved) { return choice }
        return MicrosoftWordPDF.installed ? .microsoft : .libreOffice
    }

    func renderer(for ext: String) -> Self? {
        switch ext.lowercased() {
        case "doc", "docx": return self
        default: return nil
        }
    }
}

/// Use Word's document commands on a random, read-only copy. Never address
/// the front window, change application preferences, or quit the user's Word.
enum MicrosoftWordPDF {
    static var installed: Bool {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier:"com.microsoft.Word") != nil
    }

    static func validate(_ input: URL) throws {
        if input.pathExtension.lowercased() == "doc" { return try LegacyWord.validate(input) }
        // For OOXML, allow ordinary hyperlinks but not linked images/templates.
        let package = try OfficeParts(input).package
        var remaining = 32 * 1024 * 1024
        for name in package.names where name.lowercased().hasSuffix(".rels") {
            try Task.checkCancellation()
            guard let size = package.bytes(name), size <= min(remaining, 4 * 1024 * 1024) else {
                throw DeskError("文档中的引用过多，请分段导出。")
            }
            remaining -= size
            let links = try OfficeLink.parse(package.read(name))
            if links.contains(where: { $0.external && $0.role != "hyperlink" }) {
                throw DeskError("文档引用了外部资源。请先在 Word 中嵌入图片或模板，或在首页「Word 排版」中选择 LibreOffice 预览。")
            }
        }
    }

    private static let script = """
    on run argv
        set src to POSIX file (item 1 of argv)
        set dest to item 2 of argv
        set docName to item 3 of argv
        with timeout of 120 seconds
            tell application id "com.microsoft.Word"
                -- Opening a file and reading the application version need no
                -- document access. Request it before opening a temporary copy.
                try
                    count documents
                on error number codeNumber
                    return "permission " & codeNumber
                end try
                try
                    open src confirm conversions false read only true add to recent files false
                    set staged to document docName
                    repaginate staged
                    set total to compute statistics staged statistic statistic pages
                    save as staged file name dest file format format PDF add to recent files false
                    close staged saving no
                on error number codeNumber
                    if codeNumber is not -1743 then
                        try
                            if exists document docName then close document docName saving no
                        end try
                    end if
                    return "error " & codeNumber
                end try
                return total
            end tell
        end timeout
    end run
    """

    static func export(_ input: URL, to output: URL) throws {
        guard installed else {
            throw DeskError("找不到 Microsoft Word。请安装 Word，或在首页「Word 排版」中选择 LibreOffice 预览。")
        }
        // Sandboxed Word may request access to its destination folder. Keep
        // only transient PDFs here, so one grant covers subsequent exports.
        let fm = FileManager.default
        let directory = try fm.url(for:.cachesDirectory, in:.userDomainMask, appropriateFor:nil, create:true)
            .appendingPathComponent("File Toolkit/Word PDF", isDirectory:true)
        try fm.createDirectory(at:directory, withIntermediateDirectories:true, attributes:[.posixPermissions:0o700])
        let temporary = directory.appendingPathComponent(UUID().uuidString + ".pdf")
        defer { try? fm.removeItem(at:temporary) }
        let task = Process()
        task.executableURL = URL(fileURLWithPath:"/usr/bin/osascript")
        task.arguments = ["-e",script,input.path,temporary.path,input.lastPathComponent]
        let result = Pipe()
        task.standardInput = FileHandle.nullDevice
        task.standardOutput = result
        task.standardError = FileHandle.nullDevice
        // Finish closing this copy on cancellation. Killing the script mid-save
        // would leave Word holding a document after its scratch directory is gone.
        try ProcessRunner.run(task, seconds:180, timeout:"Microsoft Word 导出超时，请检查 Word 窗口。",
                              finishOnCancel:true)
        let answer = String(decoding:result.fileHandleForReading.readDataToEndOfFile(),as:UTF8.self)
            .trimmingCharacters(in:.whitespacesAndNewlines)
        if answer == "error -1743" || answer.hasPrefix("permission ") {
            throw DeskError("未能连接到 Word。请确认 Word 可以正常打开，在系统提示中点「允许」，或到「系统设置 → 隐私与安全性 → 自动化」检查 File Toolkit 的 Word 权限，再重新加载。")
        }
        guard task.terminationStatus == 0, let pages = Int(answer), pages > 0,
              try FileStamp(temporary)?.regular == true, let pdf = CGPDFDocument(temporary as CFURL) else {
            let code = answer.hasPrefix("error ") ? "（\(answer.dropFirst(6))）" : ""
            throw DeskError("Microsoft Word 未能导出 PDF\(code)。请检查 Word 的弹窗和「Word PDF」文件夹授权，或在首页「Word 排版」中选择 LibreOffice 预览。")
        }
        guard pages == pdf.numberOfPages else {
            throw DeskError("Word 显示 \(pages) 页，导出的 PDF 有 \(pdf.numberOfPages) 页。已停止导出，请用 Word 核对分页。")
        }
        try fm.moveItem(at:temporary, to:output)
    }
}
