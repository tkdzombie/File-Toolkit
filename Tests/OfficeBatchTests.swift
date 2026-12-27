import AppKit
import PDFKit

enum OfficeBatchTests {
    static func run() throws {
        let f = try TestFiles()
        defer { f.clean() }
        var docs = [URL]()
        for i in 1...8 {
            let folder = f("dir \(i)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            let url = folder.appendingPathComponent("材料 #.rtf")
            try TextFormats.write([[["MATERIAL \(100+i)"]]], as: .rtf, to: url)
            docs.append(url)
        }
        let start = Date()
        let result = try Imported.read(docs, in: f("out"), update: { _ in })
        let seconds = Date().timeIntervalSince(start)
        try expect(result.pages.count == 8 && result.originals.count == 8, "同名文件跨目录导入")
        for (i, item) in result.pages.enumerated() {
            let text = PDFDocument(url: item.source)?.string ?? ""
            try expect(result.originals[item.source] == docs[i] && text.contains("\(101+i)"), "文件顺序或内容错乱 \(text)")
        }
        print("OK  eight same-named Office files in \(String(format: "%.2f",seconds))s")
        let incomplete = f("bad.rtf")
        try "not an RTF document".write(to: incomplete, atomically: true, encoding: .utf8)
        let staging = f("incomplete")
        try reject("中途发生格式错误应放弃整批") {
            _ = try Imported.read([docs[0],incomplete], in: staging, update: { _ in })
        }
        let left = (try? FileManager.default.contentsOfDirectory(atPath: staging.path)) ?? []
        try expect(left.isEmpty, "转换错误时残留了前面文件的预览 \(left.count)")
        print("OK  Office batch failure removes all temporary outputs")
        try TextFormats.write([[["new data"]]], as: .rtf, to: f("updated.rtf"))
        try Data(contentsOf: f("updated.rtf")).write(to: docs[0], options: .atomic)
        try reject("不应静默导出过时的 Office 预览") {
            _ = try ExportJob(pages: result.pages, tool: .word, options: .init(), originals: result.originals)
                .execute(to: f("outdated.pdf")) { _,_ in }
        }
        print("OK  Office source revision checked again before export")
    }
}
