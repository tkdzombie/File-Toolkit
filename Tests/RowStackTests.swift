import Foundation

enum RowStackTests {
    static func csv(_ f:TestFiles,_ label:String,_ content:String) throws -> URL {
        let url=f(label+".csv")
        try Data(content.utf8).write(to:url)
        return url
    }
    static func run() throws {
        let f=try TestFiles()
        defer { f.clean() }
        let a=try csv(f,"01","一月汇总\nID,区域,金额\n0003,华东,5\n0004,华南,10\nID,区域,金额\n0005,华北,15\n")
        let b=try csv(f,"02","金额,ｉｄ, 区域\n10,0004,华南\n7,0006,华东\n5,0003,华东")
        let c=try csv(f,"03","ID,名称,区域\n0003,Ａ,华北\n0001,Ｂ,华南")
        let bad=try csv(f,"bad","ID,Ｉｄ,区域\n11,10,华东")
        let gap=try csv(f,"gap","1,2,3\n4,5,6,7")
        let x=f("日报.xlsx")
        try RowBookTests.sample(x)
        let input=try RowBook.read([a,b,c,bad,gap,x])
        var options=RowOptions()
        let picks=input.grids.map { RowPick($0) }
        func build(_ indices:[Int]) throws -> RowReport {
            try RowReport.make(input,indices.map { picks[$0] },options)
        }
        try expect(picks[0].range=="A2:C6" && picks[1].range=="A1:C4" && picks[5].range=="A2:F5","识别有标题的表头")
        let first=try build([0,1])
        try expect(first.sheets.count==1 && first.sheets[0].headers==["ID","区域","金额"] &&
                   first.sheets[0].rows.map { $0[0].raw }==["0003","0004","0005","0004","0006","0003"] &&
                   first.sheets[0].rows[3][1].raw=="华南" && first.sheets[0].rows[3][2].raw=="10" &&
                   first.repeated==1 && first.outside==1,"按列名对齐，提示被略过的行")
        try reject("默认保留所有列且报告冲突") { _=try build([0,2]) }
        try reject("不能静默合并同名列") { _=try build([3]) }
        try reject("不能漏掉没有列头的数据") { _=try build([4]) }
        try reject("不能跳过缺少计算结果的公式") { _=try build([5]) }
        try reject("合并单元格不能作为表头或数据") {
            var p=picks[5];p.range="A1:F3"
            _=try RowReport.make(input,[p],options)
        }
        options.deduplicate=true
        options.source=true
        let withSource=try build([0,1])
        try expect(withSource.duplicates==2 && withSource.sheets[0].rows.count==4 &&
                   withSource.sheets[0].rows[3].suffix(3).map(\.raw)==["02.csv","02","3"],"完整行去重后追加来源")
        options.widen=true
        let wider=try build([0,2])
        try expect(wider.sheets[0].headers.prefix(4)==["ID","区域","金额","名称"] &&
                   wider.sheets[0].rows[3].prefix(4).map(\.raw)==["0003","华北","","Ａ"],"缺列补空")
        var safe=picks[5]
        safe.range="A2:F3"
        let report=try RowReport.make(input,[safe],RowOptions())
        try expect(report.formulas==1 && report.sheets[0].rows[0][1].display=="000081" &&
                   report.hiddenRows==1 && report.hiddenColumns==1 && report.outside==2,"限定区域后只取有关单元格")
        safe.range="A2:E5"
        try expect(try RowReport.make(input,[safe],RowOptions()).formulas==0,"未选中的公式不进入导出")
        var noHeader=picks[4];noHeader.range="A1:D2";noHeader.firstIsHeader=false
        let flat=try RowReport.make(input,[noHeader],RowOptions()).sheets[0]
        try expect(flat.headers==["A","B","C","D"] && flat.rows.count==2 && flat.rows[0][3].empty,"无表头文件")
        options=RowOptions()
        options.bySheet=true
        let bySheet=try build([0,2])
        try expect(bySheet.sheets.map(\.name)==["01","03"] && bySheet.sheets.map(\.rows.count)==[3,2],"按表名分别汇总")
        options=RowOptions()
        options.mode = .split
        options.key="区域"
        let group=try build([0,1])
        try expect(group.sheets.map(\.name)==["华东","华南","华北"] &&
                   group.sheets.map(\.rows.count)==[3,2,1] && group.sheets[0].rows[1][0].raw=="0006","按列值分表，稳定顺序")
        options.every=4
        let sliced=try build([0,1])
        try expect(sliced.sheets.map(\.rows.count)==[4,2] && sliced.sheets[1].headers[1]=="区域","每份重复标题")
        let unsafe=try csv(f,"组名","区域,订单\n,01\n空白,02\nC/D,03\nC:D,04\nHistory,05\nA,06\na,07\n'XXX',08")
        let names=try RowBook.read([unsafe])
        options.every=nil
        let tabs=try RowReport.make(names,[RowPick(names.grids[0])],options).sheets
        try expect(tabs.count==8 && Set(tabs.map{ $0.name.lowercased() }).count==8 &&
                   !tabs.contains(where:{ $0.name.contains("/") || $0.name.contains(":") || $0.name.hasPrefix("'") || $0.name=="History" }),
                   "名称冲突或非法时不能丢失组")
        print("OK  header matching, range selection, explicit column union, deduplication, provenance and stable grouping")
    }
}
