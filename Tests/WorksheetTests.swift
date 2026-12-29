import AppKit
import PDFKit

enum WorksheetTests {
    static func sample(_ f:TestFiles) throws -> [Sheet] {
        let url = try f.pdf("销售清单.pdf",pages:3)
        var pages = try PDFEngine.load(url)
        pages[0].correction = "编号\t数量\t单价\n001\t4\t12.50\n002\t\t18.50"
        pages[1].correction = "编号\t数量\t单价\n003\t2\t5.50\n编号\t数量\t单价"
        pages[2].correction = "编号\t数量\t总价\n004\t3\t22.20"
        return pages
    }
    @MainActor static func run() async throws {
        let f = try TestFiles()
        defer {f.clean()}
        let pages = try sample(f)
        var options = ExportOptions()
        func export(_ name:String) throws -> URL {
            try ExportJob(pages:pages,tool:.xlsx,options:options,originals:[:]).execute(to:f(name+".xlsx")) {_,_ in }
        }
        let normal = try export("默认")
        try expect(try officePart(normal,"xl/workbook.xml").contains("第 3 页"),"默认每页独立")
        options.worksheets.combine = true
        options.numericCells = true
        let joined = try export("合表")
        let a = try officePart(joined,"xl/worksheets/sheet1.xml")
        try expect(try !officePart(joined,"xl/workbook.xml").contains("第 2 页") && a.contains("<row r=\"8\">"),"合表默认不删重复行")
        options.worksheets.skipRepeatedHeader = true
        let collapsed = try export("单表头")
        let b = try officePart(collapsed,"xl/worksheets/sheet1.xml")
        try expect(!b.contains("<row r=\"8\">") && b.contains("<row r=\"7\">") &&
                    b.contains("总价") && b.contains("003") && b.contains("004"),"仅删除与首行完全相同的后续首页行")
        try expect(!b.contains("r=\"B3\"") && b.contains("r=\"C3\" t=\"n\"") && b.contains(">001<") &&
                  b.contains("<v>12.50</v>"),"保留中间空单元格、前导零与小数")
        try expect(b.contains("<autoFilter ref=\"A1:C7\"") && b.contains("state=\"frozen\""),"指定首行为表头时可筛选和冻结")
        let preset = DragPreset.capture(.xlsx,options)
        var next = ExportOptions()
        preset?.apply(to:&next)
        try expect(next.worksheets == options.worksheets && next.numericCells,"保留合并表选项")
        options.grouping = .perPage
        let split = try ExportJob(pages:pages,tool:.xlsx,options:options,originals:[:]).execute(to:f.root) {_,_ in }
        try expect(try FileManager.default.contentsOfDirectory(atPath:split.path).count == 3,"按页分文件优先")
        let oneColumn = [[["报告"],["第一行"]],[["报告"],["第二行"]]]
        try expect(options.worksheets.join(oneColumn)[0].count == 4,"不误删相同单列标题")
        print("OK  XLSX page collect, opt-in exact header removal, freeze/filter, sparse data and independent files")
        var cells = GridDraft("物料\t数量\t单价\nA\t\t8.50\nB\nC\t3\t")
        try expect(cells.width == 3 && cells.value(2,1) == "" && cells.value(1,2) == "8.50", "保留不等长行以及空格")
        cells.edit("2",row:2,column:1)
        cells.edit("9.80",row:1,column:2)
        try expect(cells.text == "物料\t数量\t单价\nA\t\t9.80\nB\t2\nC\t3\t","编辑只影响目标单元格")
        cells.edit("A\tB\nC",row:1,column:0)
        try expect(cells.value(1,0) == "A B C" && cells.rows.count == 4 && cells.width == 3, "单元格粘贴不应覆盖其他格")
        var shifted = GridDraft("编号\t数量\t单价\n0004\t90.00\n0005\t2\t34.00")
        try expect(shifted.shift(.insert, row: 1, column: 1) &&
                   shifted.text == "编号\t数量\t单价\n0004\t\t90.00\n0005\t2\t34.00", "给漏识别的数量补空格，金额右移")
        try expect(!shifted.shift(.remove, row: 1, column: 2) &&
                   shifted.value(1, 2) == "90.00", "左移不能吞掉已有数字")
        try expect(shifted.shift(.remove, row: 1, column: 1) &&
                   shifted.value(1, 1) == "90.00" && shifted.value(2, 2) == "34.00", "只移除本行空单元格")
        var wide = GridDraft(Array(repeating:"内容",count:50).joined(separator:"\t"))
        try expect(!wide.shift(.insert,row:0,column:0) && wide.editable, "不能误退出网格编辑")
        try expect(OfficeWriter.column(0) == "A" && OfficeWriter.column(26) == "AA" && OfficeWriter.column(16383) == "XFD","Excel 列名")
        print("OK  editable grid, ragged rows, safe cell paste and column letters")
    }
}
