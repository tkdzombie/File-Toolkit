import Foundation
import CoreGraphics
import Darwin

/// Runs synchronously on an export worker. Keep the whole batch private until
/// both renderers have finished and all inputs and outputs have been checked.
enum WordConverter {
    private struct ConversionError: LocalizedError {
        let message: String
        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }

    private static var bundled: URL {
        #if TESTING
        URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent(".build/office/LibreOffice.app")
        #else
        Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/LibreOffice.app")
        #endif
    }

    private static var executable: URL? {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        let apps = [
            bundled,
            URL(fileURLWithPath: "/Applications/LibreOffice.app"),
            home.appendingPathComponent("Applications/LibreOffice.app")
        ]
        return apps.map { $0.appendingPathComponent("Contents/MacOS/soffice") }
            .first { fm.isExecutableFile(atPath: $0.path) }
    }

    static var hasOffice: Bool { executable != nil }
    static var usesBundledOffice: Bool { executable == bundled.appendingPathComponent("Contents/MacOS/soffice") }
    static var includedFonts:URL? {
        usesBundledOffice ? bundled.appendingPathComponent("Contents/Resources/fonts/truetype",isDirectory:true):nil
    }
    static var engineName: String {
        guard hasOffice else { return "未安装 LibreOffice" }
        return usesBundledOffice ? "内置 LibreOffice" : "LibreOffice"
    }

    // The official macOS build binds a Unix domain socket for its unique
    // temporary profile even in headless mode. Permit only that bind, never
    // outbound connections or IP sockets.
    static var profile: String {
        """
        (version 1)(allow default)(deny network*)
        (allow network-bind (local unix-socket (regex #"^/private/tmp/OSL_PIPE_\(getuid())_SingleOfficeIPC_[0-9a-f]+$")))
        """
    }

    struct Conversion {
        let source: URL
        let target: URL
    }
    static func convert(_ source: URL, to target: URL) throws {
        try convert([Conversion(source: source, target: target)])
    }

    // Inspect archive names without unzipping files or executing document code.
    private static func hasMember(_ part: String, in file: URL) throws -> Bool {
        let lookup = Process()
        lookup.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        lookup.arguments = ["-Z1", file.path, part]
        lookup.standardInput = FileHandle.nullDevice
        lookup.standardOutput = FileHandle.nullDevice
        lookup.standardError = FileHandle.nullDevice
        lookup.environment = ["PATH": "/usr/bin:/bin"]
        try ProcessRunner.run(lookup,seconds:30,timeout:"读取 Office 文件目录超时，请检查文件。")
        return lookup.terminationReason == .exit && lookup.terminationStatus == 0
    }

    private static func verify(_ input: URL, original source: URL) throws {
        let ext = input.pathExtension
        // LibreOffice may otherwise silently import a damaged file as plain text.
        let handle = try FileHandle(forReadingFrom: input)
        let header = try handle.read(upToCount: 8) ?? Data()
        try handle.close()
        let zip = header.starts(with: [0x50, 0x4b, 0x03, 0x04])
        let binary = header.starts(with: [0xd0, 0xcf, 0x11, 0xe0, 0xa1, 0xb1, 0x1a, 0xe1])
        let rtf = header.starts(with: Data("{\\rtf".utf8))
        let valid: Bool
        switch ext {
        case "doc": valid = binary || rtf
        case "xls","ppt": valid = binary
        case "rtf": valid = rtf
        case "docx": valid = try zip && hasMember("word/document.xml", in: input)
        case "xlsx": valid = try zip && hasMember("xl/workbook.xml", in: input)
        case "pptx": valid = try zip && hasMember("ppt/presentation.xml", in: input)
        default: valid = try zip && hasMember("content.xml", in: input)
        }
        let failed = ConversionError("无法转换“\(source.lastPathComponent)”。请检查文件是否损坏或加密，也可在 Office 中另存为无密码的新版格式后重试。")
        guard valid else { throw failed }

    }

    static func convert(_ jobs: [Conversion], format: OfficeFile = .pdf,
                        wordEngine: WordPDFEngine = .libreOffice) throws {
        guard !jobs.isEmpty else { return }
        let fm = FileManager.default
        let scratch = try Scratch()
        defer { scratch.clean() }
        let work = scratch.root
        var office = [URL](), native = [Conversion](), outputs = [URL]()
        var sources = [URL: FileStamp]()
        var targets = Set<URL>()
        for job in jobs {
            try Task.checkCancellation()
            let ext = job.source.pathExtension.lowercased()
            if format != .pdf {
                guard let input = OfficeFile(rawValue:ext), input.kind == format.kind, input != format else {
                    throw ConversionError("不支持此文件的目标格式。")
                }
            }
            let source = job.source.resolvingSymlinksInPath()
            guard Tool.office.contains(ext), let stamp = try FileStamp(source), stamp.regular else {
                throw ConversionError("请选择可读取的 Office 文档。")
            }
            guard try FileStamp(job.target) == nil && targets.insert(job.target.standardizedFileURL).inserted else {
                throw ConversionError("导出位置已有同名文件，请换一个名称。")
            }
            sources[source] = stamp
            let staged = scratch.url(UUID().uuidString + "." + ext)
            try fm.copyItem(at: source, to: staged)
            try verify(staged, original: job.source)
            let output = staged.deletingPathExtension().appendingPathExtension(format.rawValue)
            if format == .pdf && wordEngine.renderer(for:ext) == .microsoft {
                try MicrosoftWordPDF.validate(staged)
                native.append(Conversion(source:staged, target:output))
            } else {
                office.append(staged)
            }
            outputs.append(output)
        }
        try Task.checkCancellation()
        if !office.isEmpty { try libreOffice(office, format:format, work:work) }
        for item in native {
            try Task.checkCancellation()
            try MicrosoftWordPDF.export(item.source, to:item.target)
        }
        for (job, output) in zip(jobs, outputs) {
            let failure = ConversionError("无法转换“\(job.source.lastPathComponent)”。请检查文件是否损坏或加密。")
            guard try FileStamp(output)?.regular == true else { throw failure }
            if format == .pdf {
                guard let pdf = CGPDFDocument(output as CFURL), pdf.numberOfPages > 0 else { throw failure }
            } else { try verify(output,original:job.source) }
        }
        for (file, version) in sources where try !version.sameContents(as: FileStamp(file)) {
            throw ConversionError("转换期间文档有变化，请重新导入。")
        }
        var published = [URL]()
        do {
            for (job, output) in zip(jobs, outputs) {
                try Task.checkCancellation()
                try fm.moveItem(at: output, to: job.target)
                published.append(job.target)
            }
        } catch {
            for url in published { try? fm.removeItem(at: url) }
            throw error
        }
    }

    private static func libreOffice(_ inputs: [URL], format: OfficeFile, work: URL) throws {
        guard let engine = executable else {
            throw ConversionError("请使用完整版，或将 LibreOffice 安装到“应用程序”文件夹后重试。")
        }
        let fm = FileManager.default
        let profile = work.appendingPathComponent("profile", isDirectory: true)
        let user = profile.appendingPathComponent("user", isDirectory: true)
        try fm.createDirectory(at: user, withIntermediateDirectories: true)
        let preferences = """
        <?xml version="1.0" encoding="UTF-8"?>
        <oor:items xmlns:oor="http://openoffice.org/2001/registry">
          <item oor:path="/org.openoffice.Office.Common/Security/Scripting">
            <prop oor:name="DisableMacrosExecution" oor:op="fuse"><value>true</value></prop>
            <prop oor:name="BlockUntrustedRefererLinks" oor:op="fuse"><value>true</value></prop>
          </item>
        </oor:items>
        """
        try preferences.write(to: user.appendingPathComponent("registrymodifications.xcu"),
                              atomically: true, encoding: .utf8)

        let task = Process()
        try configureFonts(for: task, engine: engine, work: work)
        task.currentDirectoryURL = work
        task.executableURL = URL(fileURLWithPath: "/usr/bin/sandbox-exec")
        task.arguments = [
            "-p", Self.profile, engine.path,
            "-env:UserInstallation=\(profile.absoluteString)",
            "--headless", "--norestore", "--nologo", "--nodefault",
            "--convert-to", format.filter, "--outdir", work.path
        ] + inputs.map(\.path)
        task.standardInput = FileHandle.nullDevice
        task.standardOutput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        try ProcessRunner.run(task,seconds:Double(180 + 15 * (inputs.count - 1)),timeout:"转换超时。请尝试将较大的文档分段导出。")
        guard task.terminationStatus == 0 else {
            throw ConversionError("LibreOffice 转换失败，请检查文件是否损坏或加密。")
        }
    }

    /// Headless builds use Fontconfig, which may otherwise miss all CJK fonts.
    /// Reference fonts in place; no system preferences or Office files change.
    private static func configureFonts(for task: Process, engine: URL, work: URL) throws {
        let resources = engine.deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/fontconfig")
        let assets = "/System/Library/AssetsV2"
        let names = (try? FileManager.default.contentsOfDirectory(atPath: assets)) ?? []
        let fontAssets = names.filter { $0.range(of: #"^com_apple_MobileAsset_Font[0-9]+$"#,
                                                  options: .regularExpression) != nil }
            .map { "<dir>\(assets)/\($0)</dir>" }.joined(separator: "\n")
        let config = """
        <?xml version="1.0"?>
        <!DOCTYPE fontconfig SYSTEM "urn:fontconfig:fonts.dtd">
        <fontconfig>
          <dir>/System/Library/Fonts</dir>
          <dir>/Library/Fonts</dir>
          <dir>~/Library/Fonts</dir>
          <dir>/Applications/Microsoft Word.app/Contents/Resources/DFonts</dir>
          \(fontAssets)
          <include ignore_missing="yes">conf.d</include>
          <cachedir>~/Library/Caches/File Toolkit/fontconfig</cachedir>
        </fontconfig>
        """
        let file = work.appendingPathComponent("fonts.conf")
        try config.write(to: file, atomically: true, encoding: .utf8)
        var env = ProcessInfo.processInfo.environment
        env["FONTCONFIG_FILE"] = file.path
        env["FONTCONFIG_PATH"] = resources.path
        env["LANG"] = "zh_CN.UTF-8"
        task.environment = env
    }
}
