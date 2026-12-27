import AppKit
import CoreText
import PDFKit

func officePart(_ url: URL, _ name: String) throws -> String {
    let process = Process(), pipe = Pipe()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
    process.arguments = ["-p", url.path, name]
    process.standardOutput = pipe
    try process.run()
    let result = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    guard process.terminationStatus == 0, let xml = String(data: result, encoding: .utf8) else {
        throw DeskError("无法读取 Office 内容 \(name)")
    }
    return xml
}

enum TableTests {
    static func sample(_ f: TestFiles) throws -> Sheet {
        let data = [["物料", "数量", "单价"], ["标签纸", "", "12.50"], ["A & B", "4", "-7.2"],
                    ["", "0", "0.3"], ["总计", "2", ""]]
        let pdf = try f.pdf("订单.pdf") { ctx, _ in
            for (r, row) in data.enumerated() {
                for (c, value) in row.enumerated() where !value.isEmpty {
                    ctx.textPosition = CGPoint(x: 25 + 110*c, y: 465 - 30*r)
                    CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: value,
                        attributes: [.font: NSFont(name: "PingFangSC-Regular",size: 14)!])), ctx)
                }
            }
            ctx.textPosition = CGPoint(x: 20, y: 156)
            CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: "End of table",
                attributes: [.font: NSFont.systemFont(ofSize: 13)])), ctx)
        }
        return Sheet(source: pdf)
    }
    static func run() throws {
        let f = try TestFiles()
        defer { f.clean() }
        let sheet = try sample(f)
        let rows = try TextEngine.rows(sheet)
        try expect(rows == [["物料","数量","单价"],["标签纸","","12.50"],["A & B","4","-7.2"],
                            ["","0","0.3"], ["总计","2",""], ["End of table"]], "空列缺失或发生移位 \(rows)")
        print("OK  leading, interior and trailing empty cells retained without extending into prose")
        let spaced = try f.pdf("有空隙.pdf") { ctx, _ in
            for (x, y, value, size) in [(25,460,"月份",23),(240,460,"总表",15),(25,390,"经办人",13),(140,390,"数量",13),
                                        (240,390,"日期",13),(25,340,"材料",13),(240,340,"编号",13),(25,100,"姓名",14),(240,100,"部门",14)] {
                ctx.textPosition = CGPoint(x:x,y:y)
                CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string:value,
                    attributes:[.font:NSFont(name:"PingFangSC-Regular",size:CGFloat(size))!])),ctx)
            }
        }
        let fields = try TextEngine.rows(Sheet(source: spaced))
        try expect(fields.first == ["月份", "总表"] && fields.last == ["姓名", "部门"] &&
                   fields[1] == ["经办人", "数量", "日期"], "中文分栏与标题应按坐标拆开 \(fields)")
        print("OK  spatially separated CJK fields and title")
        let values = ["0012", "13555553333", "9.80", "-35", "0", "12345678901234567", "=1+1", "11:20", "@A2", "-1+3", "3E5"]
        let workbook = f("numbers.xlsx")
        try OfficeWriter.workbook([[values]], to: workbook, numeric: true)
        let text = try officePart(workbook, "xl/worksheets/sheet1.xml")
        try expect(text.contains("<v>9.80</v>") && text.contains("<v>-35</v>") && text.contains("<v>0</v>"), "数字作为可计算的数值写入")
        try expect(text.components(separatedBy: #"t="inlineStr""#).count-1 == values.count-3 &&
                   !text.contains("<f>"), "编号、公式、日期、电话仍作文本")
        var options = ExportOptions()
        options.numericCells = true
        let url = try ExportJob(pages: [sheet], tool: .xlsx, options: options, originals: [:]).execute(to: f("订单.xlsx")) { _,_ in }
        let xml = try officePart(url, "xl/worksheets/sheet1.xml")
        try expect(xml.contains(#"r="C2" t="n""#) && !xml.contains(#"r="B2""#), "数字和列位置应同时保留")
        print("OK  opt-in numeric cells, literal formulas, dates, phone and identifiers")
    }
}
