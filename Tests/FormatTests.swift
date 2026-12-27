import AppKit

enum FormatTests {
    static func run() throws {
        let f = try TestFiles()
        defer { f.clean() }
        var page = try TableTests.sample(f)
        page.correction = "名称\t代号\t说明\nA,B\t=1+2\t\"OK\"\n<script>alert(1)</script>\t-3.50\t北京\n两|栏\t +1+2\t＠SUM(A1)"
        var second = page.duplicate()
        second.correction = "下一页\n![bad](https://invalid.example/img)\n# 文字"
        func save(_ tool: Tool, ext: String) throws -> URL {
            let job = ExportJob(pages: [page, second], tool: tool, options: .init(), originals: [:])
            try expect(!tool.pdfOutput && job.suffix == ext, "输出类型错误 \(tool)")
            return try job.execute(to: f("result." + ext)) { _,_ in }
        }
        let csv = try String(contentsOf: save(.csv, ext: "csv"), encoding: .utf8)
        try expect(csv.contains("\"A,B\",\"\t=1+2\",\"\"\"OK\"\"\"") && csv.contains("\"-3.50\"") &&
                   csv.contains("\"\t +1+2\"") && csv.contains("\"\t＠SUM(A1)\""), "CSV 公式与引号处理错误 \(csv)")
        let html = try String(contentsOf: save(.html, ext: "html"), encoding: .utf8)
        try expect(html.contains("<table>") && html.contains("<td>北京</td>") && html.contains("下一页") &&
                   !html.contains("<script>") && html.contains("&lt;script&gt;") &&
                   html.contains("default-src 'none'"), "HTML 结构与转义")
        let md = try String(contentsOf: save(.markdown, ext: "md"), encoding: .utf8)
        try expect(md.contains("| 名称 | 代号 | 说明 |") && md.contains("| --- | --- | --- |") &&
                   md.contains("两\\|栏") && !md.contains("![bad]") && !md.contains("<script>"), "Markdown 表格与文本转义 \(md)")
        let rtf = try NSAttributedString(url: save(.rtf, ext: "rtf"), options: [.documentType: NSAttributedString.DocumentType.rtf],
                                         documentAttributes: nil)
        try expect(rtf.string.contains("北京") && rtf.string.contains("下一页") && rtf.string.contains("1+2"), "RTF 中文及换页")
        print("OK  CSV field protection, static HTML, Markdown tables, RTF read-back")
    }
}
