import AppKit
import PDFKit

enum OpenFormatTests {
    static func odf(_ ext: String, _ f: TestFiles) throws -> URL {
        let url = f("测试." + ext)
        let folder = f(ext)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("META-INF"), withIntermediateDirectories: true)
        let (name, body): (String, String)
        switch ext {
        case "odt": (name,body) = ("text", "<office:text><text:p>Report 516</text:p></office:text>")
        case "ods": (name,body) = ("spreadsheet", """
        <office:spreadsheet><table:table table:name="Sheet1"><table:table-row>
        <table:table-cell office:value-type="string"><text:p>Report 517</text:p></table:table-cell>
        <table:table-cell table:formula="of:=1+2" office:value-type="float" office:value="3"><text:p>3</text:p></table:table-cell>
        </table:table-row></table:table></office:spreadsheet>
        """)
        default: (name,body) = ("presentation", """
        <office:presentation><draw:page draw:name="Slide1"><draw:frame svg:x="2cm" svg:y="2cm" svg:width="16cm" svg:height="3cm">
        <draw:text-box><text:p>Report 518</text:p></draw:text-box></draw:frame></draw:page></office:presentation>
        """)
        }
        let ns = "urn:oasis:names:tc:opendocument:xmlns:"
        let type = "application/vnd.oasis.opendocument." + name
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <office:document-content xmlns:office="\(ns)office:1.0" xmlns:table="\(ns)table:1.0" xmlns:text="\(ns)text:1.0"
        xmlns:of="\(ns)of:1.2" xmlns:draw="\(ns)drawing:1.0" xmlns:svg="\(ns)svg-compatible:1.0" office:version="1.2">
        <office:body>\(body)</office:body></office:document-content>
        """
        let manifest = """
        <?xml version="1.0" encoding="UTF-8"?>
        <manifest:manifest xmlns:manifest="\(ns)manifest:1.0" manifest:version="1.2">
        <manifest:file-entry manifest:media-type="\(type)" manifest:full-path="/"/>
        <manifest:file-entry manifest:media-type="text/xml" manifest:full-path="content.xml"/>
        </manifest:manifest>
        """
        for (path,text) in [("mimetype",type),("content.xml",xml),("META-INF/manifest.xml",manifest)] {
            try text.write(to: folder.appendingPathComponent(path), atomically: false, encoding: .utf8)
        }
        let zip = Process()
        zip.currentDirectoryURL = folder
        zip.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        zip.arguments = ["-q","-0",url.path,"mimetype","content.xml","META-INF/manifest.xml"]
        try zip.run()
        zip.waitUntilExit()
        try expect(zip.terminationStatus == 0, "ODF 夹具创建失败")
        return url
    }
    static func run() throws {
        let f = try TestFiles()
        defer { f.clean() }
        var docs = try ["odt","ods","odp"].map { try odf($0, f) }
        let rtf = f("富文本.rtf")
        try TextFormats.write([[["原始标题 519"]]], as: .rtf, to: rtf)
        docs.append(rtf)
        try expect(Tool.detect(docs) == .word, "OpenDocument 和 RTF 应自动转换")
        let result = try Imported.read(docs, in: f("preview"), update: { _ in })
        try expect(result.pages.count == 4, "OpenDocument 导入页数")
        for (i, sheet) in result.pages.enumerated() {
            let text = PDFDocument(url: sheet.source)?.string?.filter { !$0.isWhitespace } ?? ""
            try expect(text.contains("\(516+i)"), "格式 \(docs[i].pathExtension) 回读错误 \(text)")
        }
        print("OK  OpenDocument text, spreadsheet, presentation and RTF via local rendering")
    }
}
