import AppKit
import PDFKit

func expect(_ condition: @autoclosure () throws -> Bool, _ reason: String, line: Int = #line, file: String = #fileID) throws {
    guard try condition() else { throw DeskError("\(file):\(line)  \(reason)") }
}
func reject(_ reason: String, _ body: () throws -> Void) throws {
    do { try body() } catch { return }
    throw DeskError(reason)
}

struct TestFiles {
    let root: URL
    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("ToolkitTests-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    }
    func clean() { try? FileManager.default.removeItem(at: root) }
    func callAsFunction(_ name: String) -> URL { root.appendingPathComponent(name) }
    func pdf(_ name: String, pages: Int = 1, size: CGSize = .init(width: 360, height: 500),
             draw: ((CGContext, Int) -> Void)? = nil) throws -> URL {
        let url = self(name)
        var box = CGRect(origin: .zero, size: size)
        guard let ctx = CGContext(url as CFURL, mediaBox: &box, nil) else { throw DeskError("创建测试样本失败") }
        for i in 0..<pages {
            ctx.beginPDFPage(nil)
            if let draw { draw(ctx, i) }
            else {
                ctx.textPosition = CGPoint(x: 28, y: size.height - 40)
                let text = "\(name) 第 \(i + 1) 页"
                CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: text,
                    attributes: [.font: NSFont.systemFont(ofSize: 15)])), ctx)
            }
            ctx.endPDFPage()
        }
        ctx.closePDF()
        return url
    }
}

enum SafetyTests {
    static func run() throws {
        let files = try TestFiles()
        defer { files.clean() }
        let a = try files.pdf("A.pdf", pages: 3)
        let b = try files.pdf("B.pdf", pages: 2)
        let input = try PDFEngine.load(a) + PDFEngine.load(b)
        var opts = ExportOptions()
        opts.splitSize = 2
        let job = ExportJob(pages: input, tool: .split, options: opts, originals: [:])
        try expect(job.groups.map(\.count) == [2, 1, 2], "批量拆分时把 A.pdf 的末页与 B.pdf 首页拼在了一起")
        let folder = try job.execute(to: files.root) { _, _ in }
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
        try expect(names == ["A-001.pdf", "A-002.pdf", "B-001.pdf"], "拆分应按原文件重新编号")
        for name in names {
            let content = PDFDocument(url: folder.appendingPathComponent(name))?.string ?? ""
            try expect(!content.contains(name.hasPrefix("A") ? "B.pdf" : "A.pdf"), "拆分文件包含另一份文档")
        }
        print("OK  file boundaries and part names")
        let single = ExportJob(pages: try PDFEngine.load(a), tool: .organize, options: .init(), originals: [:])
        let origin = try files.pdf("表单原件.pdf")
        var converted = try PDFEngine.load(a)
        converted[0].convertedFrom = (origin,try FileStamp(origin)!)
        let detached = ExportJob(pages:converted,tool:.organize,options:.init(),originals:[:])
        try reject("页面上的来源戳也必须阻止覆盖原件") {
            _ = try detached.execute(to:origin,replace:true) { _,_ in }
        }
        converted[0].convertedFrom = nil
        converted[0].parentSource = origin
        let derived = ExportJob(pages:converted,tool:.organize,options:.init(),originals:[:])
        try reject("页面分组的父文件不能被覆盖") {
            _ = try derived.execute(to:origin,replace:true) { _,_ in }
        }
        let fm = FileManager.default
        let protected = files("保留.pdf")
        try fm.createDirectory(at: protected, withIntermediateDirectories: false)
        try Data("must stay".utf8).write(to: protected.appendingPathComponent("important"))
        var started = false
        try reject("不允许把文件夹替换成文件") {
            _ = try single.execute(to: protected, replace: true) { _, _ in started = true }
        }
        try expect(!started && fm.fileExists(atPath: protected.appendingPathComponent("important").path), "输出位置不对时，应在开始写入前拒绝")
        let existing = files("字据.pdf")
        try Data("old".utf8).write(to: existing)
        try reject("默认不覆盖其他文件") { _ = try single.execute(to: existing) { _, _ in } }
        let link = files("link.pdf")
        try fm.createSymbolicLink(at: link, withDestinationURL: existing)
        try reject("不替换软链接") { _ = try single.execute(to: link, replace: true) { _, _ in } }
        let hard = files("hard.pdf")
        try fm.linkItem(at: a, to: hard)
        try reject("不覆盖原文件的硬链接") { _ = try single.execute(to: hard, replace: true) { _, _ in } }
        let other = Data("later changes".utf8)
        try reject("不得覆盖处理期间被更改的文档") {
            _ = try single.execute(to: existing, replace: true) { _, _ in try? other.write(to: existing, options: .atomic) }
        }
        try expect(try Data(contentsOf: existing) == other, "保留更新后的目标文件")
        _ = try single.execute(to: existing, replace: true) { _, _ in }
        try expect(try Data(contentsOf: existing) == Data(contentsOf: a), "显式确认的文件可以替换")
        print("OK  directory, regular file, aliases and concurrent edits")
        let collision = files("missing.pdf")
        try fm.createSymbolicLink(at: collision, withDestinationURL: files("missing-target"))
        try expect(ExportJob.available(in: files.root, name: collision.lastPathComponent).lastPathComponent == "missing (2).pdf", "悬空链接仍占用文件名")
        let long = String(repeating: "报告🧑🏽‍💻", count: 100) + ".pdf"
        let short = ExportJob.available(in: files.root, name: long)
        try expect(short.lastPathComponent.utf8.count <= 255 && short.pathExtension == "pdf", "超长名称保留后缀")
        _ = try single.execute(to: short) { _, _ in }
        let second = ExportJob.available(in: files.root, name: long)
        try expect(second.lastPathComponent.hasSuffix(" (2).pdf") && second.lastPathComponent.utf8.count <= 255, "超长名称编号")
        let old = try Data(contentsOf: a)
        let partial = files("中途更新.pdf")
        try reject("不允许使用被修改的输入") {
            _ = try single.execute(to: partial) { _, _ in try? Data(contentsOf: b).write(to: a, options: .atomic) }
        }
        try expect(!fm.fileExists(atPath: partial.path), "不发布半成品")
        try old.write(to: a)
        try expect(folder.hasDirectoryPath, "批量导出应返回文件夹 URL，便于继续拖入处理")
        print("OK  Unicode and long names, dangling links, late source changes")
        let qa = try files.pdf("附加属性.pdf")
        let imported = try Imported.read([qa], in: files.root) { _ in }
        let stamped = ExportJob(pages: imported.pages, tool: .organize, options: .init(), originals: imported.originals)
        let oldInfo = try FileStamp(qa)
        let attr = "com.filetoolkit.test-open"
        let set = "viewed".withCString { setxattr(qa.path, attr, $0, 6, 0, 0) }
        try expect(set == 0 && oldInfo != FileStamp(qa), "修改测试样本最近打开属性")
        _ = try stamped.execute(to: files("只读属性.pdf")) { _,_ in }
        let payload = try Data(contentsOf: qa)
        try payload.write(to: qa, options: .atomic)
        try reject("真正替换输入后仍须中止") {
            _ = try stamped.execute(to: files("换过内容.pdf")) { _,_ in }
        }
        print("OK  last-open metadata ignored, replacement still caught")
    }
}
