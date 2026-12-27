import Foundation

enum RowOutputTests {
    static func run() throws {
        let f=try TestFiles()
        defer { f.clean() }
        let x=f("日报.xlsx"),safe=f("安全.xlsx"),file=f("新表.xlsx")
        try RowBookTests.sample(x)
        let input=try RowBook.read([x])
        var sel=RowPick(input.grids[0])
        sel.range="A2:F3"
        let report=try RowReport.make(input,[sel],RowOptions())
        try reject("必须确认使用已保存的计算结果") { try RowOutput.write(report,to:safe) }
        try expect(try FileStamp(safe)==nil,"确认前不得生成文件")
        try RowOutput.write(report,to:file,values:true)
        let reopen=try RowBook.read([file]),data=reopen.grids[0].lines[1].cells
        try expect(data[0]?.raw=="_x0041_" && data[1]?.display=="000081" && data[2]?.display=="2011-07-05" &&
                   data[3]?.display=="25.00%" && data[4]?.raw=="10" && data[4]?.cached==false,"重新打开数值和显示格式")
        let parts=try BookParts(file)
        let sheet=try parts.worksheet(0)
        try expect(sheet.descendants("t").allSatisfy { $0["xml:space"]==nil },"普通文字不写 xml:space")
        try expect(sheet.descendants("f").isEmpty && sheet.first("autoFilter")?["ref"]=="A1:E2" &&
                   sheet.descendants("pane").first?["state"]=="frozen" && parts.root.descendants("definedName").contains(where:{
                       $0["name"]=="_xlnm.Print_Titles" && $0.text.hasSuffix("!$1:$1")
                   }),"仅数据导出，固定首行、筛选、打印表头")
        try reject("不覆盖已有工作簿") { try RowOutput.write(report,to:file,values:true) }
        try expect(!parts.input.package.names.contains(where:{ $0.contains("external") || $0.contains("macro") }),"无外链或宏")
        let a=try RowStackTests.csv(f,"中文","部门,单号,备注\n上海,00021,=1+2\n广州,00022,@SUM(X)\n上海,00023,\"一\n二&<> \"\nO'Neil,00024,_x005F_x000A_")
        let book=try RowBook.read([a])
        var o=RowOptions()
        o.mode = .split
        o.key="部门"
        let groups=try RowReport.make(book,book.grids.map(RowPick.init),o)
        let sheets=f("分组.xlsx")
        try RowOutput.write(groups,to:sheets)
        let output=try RowBook.read([sheets])
        try expect(output.grids.map(\.name)==["上海","广州","O'Neil"] &&
                   output.grids[0].lines[1].cells[2]?.raw=="=1+2" &&
                   output.grids[0].lines[2].cells[2]?.raw=="一\n二&<> " &&
                   output.grids[1].lines[1].cells[2]?.raw=="@SUM(X)" &&
                   output.grids[2].lines[1].cells[2]?.raw=="_x005F_x000A_","分组原文与转义")
        try expect(try BookParts(sheets).worksheet(0).descendants("f").isEmpty,"不能从 CSV 注入公式")
        let first=try BookParts(sheets).worksheet(0)
        try expect(first.descendants("t").filter { $0["xml:space"]=="preserve" }.map(\.text)==["一\n二&<> "],"只保留有边界空白的属性")
        try expect(first.descendants("c").filter { ["A2","A3"].contains($0["r"]) }.compactMap { $0["s"] }.count==2,
                   "首列有独立数据样式")
        try RowOutput.write(groups,to:safe,index:1)
        try expect(try RowBook.read([safe]).grids.map(\.name)==["广州"],"单独分发时不包含别组")
        let bad=f("无效.xlsx")
        try reject("分组越界") { try RowOutput.write(groups,to:bad,index:3) }
        let old=try RowStackTests.csv(f,"旧","编号,值\n1,200\n2,700")
        let new=try RowStackTests.csv(f,"新","编号,值\n1,210\n3,850")
        let compare=try RowBook.read([old,new])
        o.mode = .compare
        o.key="编号"
        let delta=try RowReport.make(compare,compare.grids.map(RowPick.init),o)
        let path=f("核对.xlsx")
        try RowOutput.write(delta,to:path)
        let diff=try BookParts(path)
        let status=try diff.worksheet(0).first("sheetData")!.elements("row")
        let style=status.dropFirst().compactMap { $0.first("c")?["s"] }
        try expect(Set(style).count==3 && status[1].elements("c")[3]["s"] != status[1].elements("c")[1]["s"],
                   "按新增、删除、变化着色，变化单元格高亮")
        var invalid=groups
        invalid.sheets[0].rows[0].removeLast()
        try reject("不完整的行不能生成文件") { try RowOutput.write(invalid,to:bad) }
        try expect(try FileStamp(bad)==nil,"失败时没有残件")
        print("OK  XLSX output styles, literal strings, no evaluation, print titles, frozen filters, row counts, isolated dispatch and failure cleanup")
    }
}


extension RowOutputTests {
    static func exportProofs(in root:URL) throws {
        let dir=root.appendingPathComponent("rows",isDirectory:true)
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
        let old=dir.appendingPathComponent("三月.csv"),new=dir.appendingPathComponent("四月.tsv")
        try Data("单号,部门,项目,数量\n0001,销售,合同,9\n0002,采购,报价,60\n0003,销售,附件,38\n0004,财务,报销,8\n0005,采购,发票,7".utf8).write(to:old)
        try Data("数量\t单号\t部门\t项目\n9\t0001\t销售\t合同\n65\t0002\t采购\t报价\n38\t0003\t销售\t说明\n8\t0004\t财务\t报销\n11\t0006\t行政\t名片".utf8).write(to:new)
        let files=try RowBook.read([old,new])
        var options=RowOptions()
        for mode in RowOptions.Mode.allCases {
            options.mode=mode
            options.key=mode == .split ? "部门":"单号"
            options.source=mode == .stack
            let sheet=try RowReport.make(files,files.grids.map(RowPick.init),options)
            try RowOutput.write(sheet,to:dir.appendingPathComponent(mode.rawValue+".xlsx"))
        }
        let complex=dir.appendingPathComponent("公式.xlsx")
        try RowBookTests.sample(complex)
        let input=try RowBook.read([complex])
        var p=RowPick(input.grids[0])
        p.range="A2:F3"
        try RowOutput.write(RowReport.make(input,[p],RowOptions()),to:dir.appendingPathComponent("固定.xlsx"),values:true)
        let dates=dir.appendingPathComponent("核对日期.xlsx")
        try RowBookTests.sample(dates,more:"""
        <row r="7"><c r="A7" t="inlineStr"><is><t>日期</t></is></c>
        <c r="C7" t="inlineStr"><is><t>时间</t></is></c>
        <c r="D7" t="inlineStr"><is><t>备注</t></is></c></row>
        <row r="8"><c r="A8" t="d"><v>2024-02-29</v></c>
        <c r="C8" t="d"><v>2024-02-29T14:16:52.138</v></c>
        <c r="D8" t="inlineStr" s="5"><is><t>隐藏的备注</t></is></c></row>
        <row r="9"><c r="A9" t="d"><v>2024-03-01</v></c>
        <c r="C9" t="d"><v>17:13:00.150</v></c>
        <c r="D9" t="inlineStr"><is><t>=1+1</t></is></c></row>
        """)
        let content=try RowBook.read([dates])
        var range=RowPick(content.grids[0])
        range.range="A7:D9"
        let clean=try RowReport.make(content,[range],RowOptions())
        try expect(clean.hiddenCells==1 && clean.formulas==0 && clean.skipped,"原表隐藏值和未选的公式不导出")
        try RowOutput.write(clean,to:dir.appendingPathComponent("可见日期.xlsx"))
        options.criteria=[.init(left:"部门",right:"部门")]
        options.mode = .compare
        options.key="单号"
        options.compact=true
        let compact=try RowReport.make(files,files.grids.map(RowPick.init),options)
        try RowOutput.write(compact,to:dir.appendingPathComponent("逐项核对.xlsx"))
    }
}
