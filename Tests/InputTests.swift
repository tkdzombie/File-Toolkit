import AppKit
import PDFKit

enum InputTests {
    static func run() throws {
        let f = try TestFiles()
        defer { f.clean() }
        let txt = f("笔记.txt"), md = f("说明.md"), wide = f("宽字符.txt")
        let long = (1...164).map { "检查编号 A\($0)B，中文测试，& < 1 > 0。" }.joined(separator: "\r\n")
        try long.write(to: txt, atomically: true, encoding: .utf8)
        try "标题 TEST 826".write(to: wide, atomically: true, encoding: .utf16)
        let markup = """
        # 示例标题

        这是一份 **中文** 清单。

        - 项目一
        - 项目二

        | 名称 | 数量 |
        | --- | ---: |
        | 纸张 | 504 |

        ## 结论
        只保留 [链接标题](https://example.invalid/)。
        """
        try markup.write(to: md, atomically: true, encoding: .utf8)
        let source = [txt, md, wide]
        try expect(Tool.detect(source) == .word, "拖入文字和 Markdown 自动转 PDF")
        let result = try Imported.read(source, in: f("源"), update: { _ in })
        func pdf(_ original: URL) throws -> (String, Int) {
            guard let url = result.originals.first(where: { $0.value == original })?.key,
                  let doc = PDFDocument(url: url) else { throw DeskError("未导入 \(original.lastPathComponent)") }
            return (doc.string?.filter { !$0.isWhitespace } ?? "", doc.pageCount)
        }
        let plain = try pdf(txt)
        try expect(plain.1 > 2 && (1...164).allSatisfy({ plain.0.contains("A\($0)B") }), "长文本分页丢行")
        let parsed = try pdf(md)
        try expect(parsed.0.contains("示例标题") && parsed.0.contains("中文") && parsed.0.contains("纸张504") &&
                   parsed.0.contains("链接标题") && !parsed.0.contains("example.invalid") && !parsed.0.contains("**") &&
                   !parsed.0.contains("---") && !parsed.0.contains("#"), "Markdown 解析 \(parsed)")
        try expect(try pdf(wide).0.contains("标题TEST826"), "读取 UTF-16 文本")
        let bad = f("二进制.txt")
        try Data([0, 0, 5, 20, 235, 0, 2]).write(to: bad)
        try reject("二进制伪装成 TXT") { _ = try Imported.read([bad], in: f("失败"), update: { _ in }) }
        print("OK  text and Markdown import, long pagination, UTF-16 and binary rejection")
        let rows = [["编号","名称","备注"],["0012","a,b","He said \"Hi\""],["A3","北京","一行\n二行"],["A4","","=1+1"]]
        let csv = f("报价.csv")
        let examples = "\u{feff}编号,名称,备注\r\n0012,\"a,b\",\"He said \"\"Hi\"\"\"\r\nA3,北京,\"一行\r\n二行\"\r\nA4,,=1+1\r\n"
        try Data(examples.utf8).write(to: csv)
        try expect(try TextInput.table(csv) == rows, "CSV 引号及单元格内部换行")
        let tsv = f("分隔.tsv")
        try "ID\t名称\t数字\n1\t笔记本\t\n".write(to: tsv, atomically: true, encoding: .utf8)
        try expect(try TextInput.table(tsv) == [["ID","名称","数字"],["1","笔记本",""]], "TSV 末尾空格")
        let malformed = f("错误.csv")
        try "1,\"文字\n2,3\n".write(to: malformed, atomically: false, encoding: .utf8)
        try reject("未闭合的 CSV 引号") { _ = try TextInput.table(malformed) }
        let data = try Imported.read([csv], in: f("表格"), update: { _ in })
        let xlsx = try ExportJob(pages: data.pages, tool: .xlsx, options: .init(), originals: data.originals)
            .execute(to: f("报价.xlsx")) { _,_ in }
        let xml = try officePart(xlsx, "xl/worksheets/sheet1.xml")
        try expect(xml.contains("0012") && xml.contains("一行\n二行") && xml.contains("=1+1") && !xml.contains("<f>"),
                   "CSV 转表格保留真实单元格，不执行公式")
        let proof = PDFDocument(url: data.pages.first!.source)?.string ?? ""
        try expect(proof.contains("北京") && proof.contains("0012"), "CSV 预览文字有误 \(proof)")
        print("OK  CSV and TSV quoting, typed spreadsheet export, real preview and no evaluation")
    }
}
