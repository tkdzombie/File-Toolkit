import Foundation

enum RowPairTests {
    static func run() throws {
        let f=try TestFiles()
        defer { f.clean() }
        let a=try RowStackTests.csv(f,"订单","ID,组别,金额\n0002,华北,8\n0001,华南,19\n0001,华南,38\n0003,华西,0\n,华东,6")
        let b=try RowStackTests.csv(f,"索引","编号,姓名,组别,金额\n0001,甲,苏,9\n0002,乙,浙,8\n0004,丁,京,5")
        let c=try RowStackTests.csv(f,"错表","编号,姓名\n0001,甲\n0002,乙\n0001,同名")
        let old=try RowStackTests.csv(f,"上月","ID,组别,金额\n0002,华北,8\n0001,华南,19\n0003,华西,0")
        let new=try RowStackTests.csv(f,"当月","金额,编号,组别\n8,0002,华北\n19,0001,华东\n5,0004,华北")
        let loose=try RowStackTests.csv(f,"大小写","编号,姓名\nＡBC ,全角\nabc,半角")
        let x=f("日报.xlsx")
        try RowBookTests.sample(x)
        let pad=try RowStackTests.csv(f,"补零","编号,姓名\n000081,正好\n81,缺位")
        let input=try RowBook.read([a,b,c,old,new,loose,x,pad])
        var choices=input.grids.map(RowPick.init)
        var options=RowOptions()
        options.mode = .match
        options.key="ID"
        options.otherKey="编号"
        func build(_ a:Int,_ b:Int) throws -> RowReport {
            try RowReport.make(input,[choices[a],choices[b]],options)
        }
        let join=try build(0,1)
        let sheet=join.sheets[0]
        try expect(sheet.rows.count==5 && join.matched==3 && join.unmatched==2 && join.unused==1,"左表保持原顺序和重复，空键标记未匹配")
        try expect(sheet.headers==["ID","组别","金额","姓名","组别 · 对照","金额 · 对照","匹配状态"] &&
                   sheet.rows[1].map(\.raw)==["0001","华南","19","甲","苏","9","已匹配"] &&
                   sheet.rows[2][3].raw=="甲" && sheet.rows[3][3].empty && sheet.rows[4].last?.raw=="未匹配",
                   "加列匹配，保留重名数据和未命中记录")
        try reject("不能擅取第一条重复结果") { _=try build(0,2) }
        options.extra=["姓名"]
        try expect(try build(0,1).sheets[0].headers==["ID","组别","金额","姓名","匹配状态"],"指定取回列")
        options.extra=[]
        try reject("不可不选返回列") { _=try build(0,1) }
        options.extra=nil
        options.relaxed=true
        try reject("宽松匹配后的重复键也要提示") { _=try build(0,5) }
        options.relaxed=false
        options.key="单号"
        choices[6].range="A2:E3"
        let padded=try build(6,7)
        try expect(padded.matched==1 && padded.sheets[0].rows[0].suffix(2).first?.raw=="正好","编号的前导零影响匹配")
        options.key="ID"
        options.mode = .compare
        let check=try build(3,4)
        let diff=check.sheets[0]
        try expect(check.same==1 && check.changed==1 && check.removed==1 && check.added==1 && diff.rows.count==3,"增删改和未变的记录数")
        try expect(diff.headers==["状态","ID","差异列","原 · 组别","新 · 组别","原 · 金额","新 · 金额"] &&
                   diff.rows[0].map(\.raw)==["变化","0001","组别","华南","华东","19","19"] &&
                   diff.rows[1].map(\.raw)==["删除","0003","","华西","","0",""] &&
                   diff.rows[2].map(\.raw)==["新增","0004","","","华北","","5"] &&
                   diff.changes[0]==IndexSet([3,4]),"核对报告并排展示变化位置")
        try reject("禁止按不唯一的旧键核对") { _=try build(0,4) }
        try reject("不能无提示忽略另一表多出的列") { _=try build(3,1) }
        options.compact=true
        let detailed=try build(3,4)
        try expect(detailed.sheets[0].headers==["状态","ID","字段","原值","新值"] &&
                   detailed.sheets[0].rows[0].map(\.raw)==["变化","0001","组别","华南","华东"] &&
                   detailed.sheets[0].changes[0]==IndexSet([3,4]) && detailed.count==5 &&
                   detailed.removed==1 && detailed.added==1,"按改动单元格生成紧凑报告")
        options.common=true
        let common=try build(3,1)
        try expect(common.omitted==["姓名"] && common.changed==2 && common.removed==1 && common.added==1,
                   "明确选择后按同名列核对，保留略过列名")
        options.compact=false
        options.common=false
        options.keepSame=true
        try expect(try build(3,4).sheets[0].rows[0][0].raw=="相同","保留相同项")
        options.keepSame=false
        options.otherKey="ID"
        let twin=try RowStackTests.csv(f,"一致","金额,组别,ID\n0,华西,0003\n19,华南,0001\n8,华北,0002")
        let same=try RowBook.read([old,twin])
        let identical=try RowReport.make(same,same.grids.map(RowPick.init),options)
        try expect(identical.same==3 && identical.count==0,"调整行列顺序的内容仍一致")
        for (v,expected) in [("-0.00","0"),("001.20000","1.2"),("1E-2","0.01"),("7.28E+5","728000"),
                              ("9007199254740993.0","9007199254740993"),("0.5","0.5"),("-.5","-0.5")] {
            try expect(RowReport.decimal(v)==expected,"保留数字有效位 "+v)
        }
        print("OK  safe keyed joins, selected columns, padded identifiers, unique keys, inserted, changed, removed and same records")
    }
}
