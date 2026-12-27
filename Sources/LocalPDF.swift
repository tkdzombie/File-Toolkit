import Foundation
import Darwin

/// Private scratch space for a single job. No recent-file or preference records.
struct Scratch {
    let root: URL
    init() throws {
        let fm = FileManager.default
        root = fm.temporaryDirectory.appendingPathComponent("FileToolkit-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    }
    func url(_ name: String) -> URL { root.appendingPathComponent(name) }
    func clean() { try? FileManager.default.removeItem(at: root) }
}

/// Process isolation keeps large PDF rewrites cancellable. No shell is involved.
enum LocalPDF {
    private static var binary: URL {
        #if TESTING
        return URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(".build/qpdf/bin/qpdf")
        #else
        return Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/qpdf")
        #endif
    }

    enum Helper:String { case qpdf, composer = "PageComposer", editor = "ContentEditor" }
    static func run(_ options: [String], stdin: Data? = nil, output: URL? = nil, helper: Helper = .qpdf,
                    generatedForm: Bool = false, strict: Bool = false) throws {
        try Task.checkCancellation()
        let tool = binary.deletingLastPathComponent().appendingPathComponent(helper.rawValue)
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/sandbox-exec")
        task.arguments = ["-p", "(version 1)(allow default)(deny network*)", tool.path] + options
        let diagnostics = try Scratch()
        defer { diagnostics.clean() }
        let notes = diagnostics.url("diagnostics")
        var warnings: FileHandle?
        if stdin == nil {
            try Data().write(to: notes, options: .withoutOverwriting)
            warnings = try FileHandle(forWritingTo: notes)
        }
        defer { try? warnings?.close() }
        task.standardError = warnings ?? FileHandle.nullDevice
        task.environment = ["PATH": "/usr/bin:/bin", "LANG": "en_US.UTF-8", "TMPDIR": NSTemporaryDirectory()]
        var log: FileHandle?
        if let output {
            try Data().write(to: output, options: [.withoutOverwriting])
            log = try FileHandle(forWritingTo: output)
        }
        defer { try? log?.close() }
        task.standardOutput = log ?? FileHandle.nullDevice
        let pipe = Pipe()
        if stdin != nil { task.standardInput = pipe }
        else { task.standardInput = FileHandle.nullDevice }
        // Only short option records (no filenames or file contents) use the pipe.
        if let stdin {
            guard stdin.count < 4096 else { throw DeskError("参数过长。") }
            try pipe.fileHandleForWriting.write(contentsOf: stdin)
            try pipe.fileHandleForWriting.close()
        }
        try ProcessRunner.run(task,seconds:300,timeout:"处理 PDF 超时，请减少一次导出的页面数。")
        // PDFKit can leave unused entries with offset zero in its cross-reference
        // table. qpdf recovers them. Do not suppress unrelated structural errors.
        if !strict, task.terminationReason == .exit && task.terminationStatus == 3, warnings != nil,
           ExportJob.bytes(notes) < 2_000_000, let message = try? String(contentsOf: notes, encoding: .utf8) {
            let lines = message.split(separator: "\n")
            // PDFKit writes some widget appearance streams without /Length.
            // Recover only freshly generated appearances and recheck strictly.
            if generatedForm, lines.contains(where: { $0.contains("recovered stream length:") }),
               lines.allSatisfy({ line in
                   line.contains("stream dictionary lacks /Length key") ||
                   line.contains("attempting to recover stream length") ||
                   line.contains("recovered stream length:") ||
                   line.contains("object has offset 0 - a common error handled correctly") ||
                   line.hasPrefix("qpdf: operation succeeded with warnings")
               }) { return }
            if lines.contains(where: { $0.contains("object has offset 0 - a common error handled correctly") }),
               lines.allSatisfy({ $0.contains("object has offset 0 - a common error handled correctly") ||
                   $0.hasPrefix("qpdf: operation succeeded with warnings") }) { return }
        }
        guard task.terminationReason == .exit, task.terminationStatus == 0 else {
            throw DeskError("PDF 结构异常或写入失败，请检查文件和磁盘空间。")
        }
    }
}

extension LocalPDF {
    static func clean(_ source:URL,to output:URL) throws {
        try run(["clean",source.path,output.path],helper:.composer)
    }
    static func protect(_ source: URL, to target: URL, options: ExportOptions) throws {
        guard options.validPassword else { throw DeskError("请填写并确认打开密码，最长 127 字节。") }
        // No password is stored in argv, a temporary file, or application defaults.
        var rng = SystemRandomNumberGenerator()
        let owner = Data((0..<32).map { _ in UInt8.random(in: .min ... .max, using: &rng) }).base64EncodedString()
        let record = ["--password-mode=unicode", "--encrypt", "--user-password=" + options.password,
                      "--owner-password=" + owner, "--bits=256", "--", ""].joined(separator: "\n")
        // PDFKit can attempt to load objects from compressed object streams
        // before the open password is available. Keep ordinary streams compressed.
        try run([source.path, "--object-streams=disable", "@-", target.path], stdin: Data(record.utf8))
    }
}

extension LocalPDF {
    /// Preserve the original page streams and Unicode maps during a plain merge.
    /// The caller has checked assembly permission and page indices.
    static func assemble(_ pages: [Sheet], to output: URL) throws {
        var args = ["--empty", "--pages"]
        var turns = [Int: [String]]()
        var i = 0
        while i < pages.count {
            let source = pages[i].source
            var indices = [String]()
            while i < pages.count && pages[i].source == source {
                let rotation = (pages[i].turns % 4 + 4) % 4
                if rotation > 0 { turns[rotation, default: []].append(String(i + 1)) }
                indices.append(String(pages[i].index + 1))
                i += 1
            }
            args += [source.path, indices.joined(separator: ",")]
        }
        args.append("--")
        for key in turns.keys.sorted() {
            args.append("--rotate=+\(90 * key):" + (turns[key] ?? []).joined(separator: ","))
        }
        args.append(output.path)
        if args.reduce(0, { $0 + $1.utf8.count + 16 }) < 160_000 { return try run(args) }
        guard !args.contains(where: { $0.contains(where: \.isNewline) }) else {
            throw DeskError("文件名含换行符。请改名后再批量导入。")
        }
        let scratch = try Scratch()
        defer { scratch.clean() }
        let file = scratch.url("pages.txt")
        try args.joined(separator: "\n").write(to: file, atomically: true, encoding: .utf8)
        try run(["@" + file.path])
    }
}
