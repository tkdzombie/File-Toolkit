import Foundation

enum RowBookTests {
    static func sample(_ file:URL,modern:Bool=false,more:String="",properties:String="") throws {
        let p=OPCOutput(),ns=BookParts.ns
        let mime="application/vnd.openxmlformats-officedocument.spreadsheetml."
        func add(_ name:String,_ type:String,_ body:String) throws {
            try p.add("xl/"+name+".xml",type:mime+type+"+xml") { Data(body.utf8) }
        }
        let main="xl/workbook.xml"
        try p.relate("",[OfficeLink("r1","officeDocument",main)])
        try p.relate(main,[OfficeLink("r1","worksheet","worksheets/main.xml"),
                           OfficeLink("r2","worksheet","worksheets/private.xml"),
                           OfficeLink("r3","styles","styles.xml"),OfficeLink("r4","sharedStrings","sharedStrings.xml")])
        try add("workbook","sheet.main","""
        <workbook xmlns="\(ns)" xmlns:r="\(OfficeWriter.rel)">
        <workbookPr date1904="\(modern ? 0:1)"/><sheets>
        <sheet name="日报" sheetId="1" r:id="r1"/><sheet name="备份" sheetId="2" state="veryHidden" r:id="r2"/>
        </sheets></workbook>
        """)
        try add("sharedStrings","sharedStrings","""
        <sst xmlns="\(ns)"><si><r><t>组</t></r><r><t>别</t></r><rPh sb="0" eb="1"><t>ignore</t></rPh></si>
        <si><t>_x005F_x0041_</t></si></sst>
        """)
        try add("styles","styles","""
        <styleSheet xmlns="\(ns)"><numFmts count="3"><numFmt numFmtId="164" formatCode="000000"/>
        <numFmt numFmtId="165" formatCode="yyyy-mm-dd"/><numFmt numFmtId="166" formatCode=";;;"/></numFmts>
        <cellXfs count="6"><xf numFmtId="0"/><xf numFmtId="164"/><xf numFmtId="165"/>
        <xf numFmtId="10"/><xf numFmtId="20"/><xf numFmtId="166"/></cellXfs></styleSheet>
        """)
        try add("worksheets/private","worksheet","""
        <worksheet xmlns="\(ns)"><sheetData><row r="1"><c r="A1" t="inlineStr"><is><t>私有工作表</t></is></c></row></sheetData></worksheet>
        """)
        try add("worksheets/main","worksheet","""
        <worksheet xmlns="\(ns)">\(properties)<cols><col min="2" max="2" hidden="1"/></cols><sheetData>
        <row r="1"><c r="A1" t="inlineStr"><is><t>报表</t></is></c></row>
        <row r="2"><c r="A2" t="s"><v>0</v></c><c r="C2" t="inlineStr"><is><t>单号</t></is></c>
          <c r="D2" t="inlineStr"><is><t>日期</t></is></c><c r="E2" t="inlineStr"><is><t>折扣</t></is></c>
          <c r="F2" t="inlineStr"><is><t>金额</t></is></c></row>
        <row r="3"><c r="A3" t="s"><v>1</v></c><c r="B3" t="inlineStr"><is><t>隐藏列</t></is></c>
          <c r="C3" s="1"><v>81</v></c><c r="D3" s="2"><v>\(modern ? 40729:39267)</v></c>
          <c r="E3" s="3"><v>0.25</v></c><c r="F3"><f>E3*40</f><v>10</v></c></row>
        <row r="4" hidden="true"><c r="A4"><v>940</v></c></row>
        <row r="5"><c r="A5" t="b"><v>1</v></c><c r="D5" s="4"><v>0.5</v></c>
          <c r="F5"><f>3*9</f><v/></c></row>
        \(more)</sheetData><mergeCells count="1"><mergeCell ref="A1:F1"/></mergeCells></worksheet>
        """)
        try p.write(to:file)
    }

    static func run() throws {
        let f=try TestFiles()
        defer { f.clean() }
        let csv=f("1.csv"),tsv=f("2.tsv"),x=f("日报.xlsx"),other=f("日报2.xlsx")
        try Data("组别,单号,金额\r\n\"A,B\",000031,25\r\n\"换\n行\",=A1,007".utf8).write(to:csv)
        try Data("金额\t组别\t单号\n7\t乙\t00011".utf8).write(to:tsv)
        try sample(x)
        try sample(other,modern:true)
        let batch=try RowBook.read([csv,x,tsv,other])
        try expect(batch.grids.map(\.name)==["1","日报","2","日报"] && batch.hiddenSheets==2,"按导入顺序只读可见表")
        let csvRows=batch.grids[0].lines,grid=batch.grids[1]
        try expect(csvRows[1].cells[0]?.raw=="A,B" && csvRows[2].cells[0]?.raw=="换\n行" &&
                   csvRows[2].cells[1]?.kind == .text && csvRows[2].cells[1]?.cached==false,"保留原文，不执行 CSV 公式")
        try expect(grid.lines.map(\.number)==[1,2,3,5] && grid.lines[2].cells[1]==nil &&
                   grid.hiddenRows==1 && grid.hiddenColumns==1,"保留坐标，排除隐藏行列")
        let row=grid.lines[2].cells
        try expect(grid.lines[1].cells[0]?.raw=="组别" && row[0]?.raw=="_x0041_","富文本拼接、略过注音、Excel 转义")
        try expect(row[2]?.display=="000081" && row[2]?.kind == .number && row[3]?.display=="2011-07-05" &&
                   row[3]?.raw==batch.grids[3].lines[2].cells[3]?.raw && row[4]?.display=="25.00%","编号、跨纪元日期与百分比")
        try expect(row[5]?.raw=="10" && row[5]?.cached==true && grid.lines[3].cells[5]?.kind == .missing &&
                   grid.lines[3].cells[0]?.kind == .boolean && grid.lines[3].cells[3]?.display=="12:00",
                   "公式只读现有值，时间不作日期偏移")
        let bad=f("异常.xlsx")
        try sample(bad,more:#"<row r="6"><c r="A7"><v>8</v></c></row>"#)
        try reject("不能把单元格错放到另一行") { _=try RowBook.read([bad]) }
        let wide=f("too-wide.csv")
        try Data(String(repeating:",",count:16_384).utf8).write(to:wide)
        try reject("无末尾换行也不能超过 Excel 的列上限") { _=try RowBook.read([wide]) }
        try Data("a,\u{0301}b\nx,\"c\"\"d\"".utf8).write(to:wide)
        let strange=try RowBook.read([wide])
        try expect(strange.grids[0].lines[0].cells[1]?.raw=="\u{0301}b" &&
                   strange.grids[0].lines[1].cells[1]?.raw=="c\"d","分隔符按 Unicode 标量读取")
        for address in ["A0","A01","Y","99","XFE1","A1048577","B2:A1","1A","A1:"] {
            try reject("应拒绝无效坐标 "+address) { _=try CellSpan(address) }
        }
        try expect(try CellSpan(" $a$2 ： XFD1048576 ").ref=="A2:XFD1048576","绝对地址")
        try expect(RowFormat(id:14).show("60")=="1900-02-29" && RowFormat(id:14).show("61")=="1900-03-01",
                   "1900 日期序号兼容 Excel")
        try reject("阻止无效 Excel 字符") { _=try RowValue.decoded("_x0002_") }
        try reject("不能丢失无效代理项") { _=try RowValue.decoded("_xD800_") }
        try expect(try RowValue.decoded("_xD83D__xDE00_")=="😀","UTF16 代理项")
        try reject("非数值") { _=try RowFormat().numeric("1E999999",from1904:false,cached:false) }
        try interchangeDates(f)
        let mask=f("隐藏值.xlsx")
        try sample(mask,more:"""
        <row r="6" hidden="0"><c r="A6" t="inlineStr"><is><t>公开</t></is></c>
        <c r="C6" t="inlineStr" s="5"><is><t>内部</t></is></c>
        <c r="D6" s="5"><f>1+2</f><v>3</v></c></row>
        <row r="7" ht="0"><c r="A7"><v>1</v></c></row>
        """,properties:#"<sheetFormatPr defaultRowHeight="15" zeroHeight="1"/>"#)
        let only=try RowBook.read([mask]).grids[0]
        try expect(only.lines.count==1 && only.lines[0].number==6 && only.lines[0].cells.count==1 &&
                   only.lines[0].cells[0]?.raw=="公开","排除默认隐藏行和用分号隐藏的内容")
        var names=Set<String>()
        try expect(!RowReport.tabName("_x000D_",existing:&names).contains("_x000D_"),"表名不能变成回车")
        try expect(RowFormat(code:"¥#,##0.00").show("-12008.2")=="-¥12,008.20" &&
                   RowFormat(code:"[$￥-804]#,##0.00;[Red]-#,##0.00").show("1800")=="￥1,800.00" &&
                   RowFormat(code:"\"€\"0.00").show("0.1")=="€0.10" &&
                   RowFormat(id:4).show("1060.1")=="1,060.10","预览区分金额与普通数字")
        print("OK  XLSX CSV TSV literal inputs, rich strings, sparse columns, dates, hidden data and cached values")
    }

    private static func interchangeDates(_ f:TestFiles) throws {
        let x=f("ISO.xlsx")
        try sample(x,more:"""
        <row r="6"><c r="A6" t="d"><v>2011-07-05</v></c>
        <c r="C6" t="d"><v>2011-07-05T09:30:16.123</v></c>
        <c r="D6" t="d"><v>2011-07-05T09:30:16.124</v></c>
        <c r="E6" t="d"><v>13:00:00</v></c><c r="F6" t="d"><v>1900-02-28</v></c></row>
        """)
        let lines=try RowBook.read([x]).grids[0].lines
        let row=lines[4].cells
        try expect(row[0]?.kind == .number && row[0]?.raw=="40729" && RowReport.equal(row[0]!,lines[2].cells[3]!),
                   "ISO 日期与 1904 系统日期匹配")
        try expect(row[2]?.display=="2011-07-05 09:30:16.123" && row[4]?.display=="13:00:00" &&
                   row[5]?.raw=="59" && RowReport.token(row[2]!,relaxed:false) != RowReport.token(row[3]!,relaxed:false),
                   "区分毫秒时间与午夜，保留 1900 年早期日期")
        for invalid in ["2023-02-29","2026-04-31","24:00:00","21:01:60","2026-1-3","2023-12-01T","hello"] {
            let x=f("bad-"+invalid.replacingOccurrences(of:":",with:"-")+".xlsx")
            try sample(x,more:"<row r=\"7\"><c r=\"A7\" t=\"d\"><v>\(invalid)</v></c></row>")
            try reject("不可写入无效日期 "+invalid) { _=try RowBook.read([x]) }
        }
    }
}
