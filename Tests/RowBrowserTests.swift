import Foundation

enum RowBrowserTests {
    static func run() throws {
        let f=try TestFiles()
        defer { f.clean() }
        let x=f("源.xlsx")
        try RowBookTests.sample(x)
        let book=try RowBook.read([x]),grid=book.grids[0]
        var pick=RowPick(grid)
        let raw=RowDisplay(id:UUID(),position:0,contents:.source(grid,grid.usedColumns,pick))
        try expect(raw.rowCount==4 && raw.headers==["A","C","D","E","F"] && raw.rowNumber(3)==5,
                   "原坐标中保留跳过的行列")
        try expect(raw.drag(from:.init(3,3),to:.init(1,0))?.ref=="A2:E5","反向拖选按 A1 坐标")
        try expect(raw.drag(from:.init(0,0),to:.init(4,2))==nil,"拖动不允许落到范围外")
        try expect(raw.value(.init(2,1)).display=="000081" && raw.value(.init(3,4)).kind == .missing,"表格预览使用显示值")
        try expect(try raw.search("８１")==[.init(2,1)] && raw.search("待重算")==[.init(3,4)],"支持全半角查找")
        pick.range="A2:F3"
        let result=try RowReport.make(book,[pick],RowOptions())
        let preview=RowDisplay(id:result.id,position:0,contents:.result(result.sheets[0]))
        try expect(try preview.search("25.00%")==[.init(0,3)] && preview.rowNumber(0)==2 &&
                   preview.drag(from:.init(0,0),to:.init(0,2))==nil,"结果只读，日期和百分比按显示值查找")
        try expect(try preview.search("").isEmpty && preview.search("_X0041_")==[.init(0,0)],"不区分大小写")
        try expect(raw.headerFrom(2)?.ref=="A3:F5" && raw.headerFrom(1)?.ref=="A2:F5","点行号即可设起始行")
        print("OK  source and report coordinates, reverse drag, header selection, typed preview and searchable cells")
    }
}
