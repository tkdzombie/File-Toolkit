import Foundation

enum RowKeyTests {
    static func run() throws {
        let f=try TestFiles()
        defer { f.clean() }
        let a=try RowStackTests.csv(f,"原","订单号,货号,金额,备注\n001,21,32,甲\n001,22,88,乙\n001,23,20,丙\n002,21,12,甲")
        let b=try RowStackTests.csv(f,"新","单号,商品,备注,金额\n001,22,乙,98\n001,21,甲,32\n001,24,甲,13\n002,21,丁,15")
        let book=try RowBook.read([a,b])
        var o=RowOptions()
        o.mode = .match
        o.key="订单号"
        o.otherKey="单号"
        func report() throws -> RowReport { try RowReport.make(book,book.grids.map(RowPick.init),o) }
        try reject("只匹配单号无法确定商品") { _=try report() }
        o.criteria=[.init(left:"货号",right:"商品")]
        let link=try report()
        try expect(link.matched==3 && link.unmatched==1 && link.unused==1 && link.sheets[0].headers.count==7 &&
                   link.sheets[0].rows[1].suffix(3).map(\.raw)==["乙","98","已匹配"],"以商品和编号共同确定取回记录")
        o.mode = .compare
        let check=try report()
        try expect(check.same==1 && check.changed==2 && check.added==1 && check.removed==1 &&
                   check.sheets[0].rows[0].map(\.raw)==["变化","001","22","金额","88","98","乙","乙"] &&
                   check.sheets[0].rows[1].prefix(3).map(\.raw)==["删除","001","23"] &&
                   check.sheets[0].changes[0]==IndexSet([4,5]),"多列编号核对")
        o.compact=true
        let short=try report()
        try expect(short.sheets[0].headers==["状态","订单号","货号","字段","原值","新值"] &&
                   short.sheets[0].rows.count==7 && short.sheets[0].rows[4].map(\.raw)==["变化","002","21","备注","甲","丁"] &&
                   short.sheets[0].changes[4]==IndexSet([4,5]),"多列紧凑对照")
        o.criteria.append(.init(left:"备注",right:"备注"))
        let details=try report()
        try expect(details.changed==1 && details.added==2 && details.removed==2 && details.same==1,
                   "三列匹配时区分新增和变更")
        o.criteria.append(.init(left:"备注",right:"金额"))
        try reject("一列不能重复使用") { _=try report() }
        let c=try RowStackTests.csv(f,"X","单号,商品,值\n甲-乙,丙,1\n甲,乙-丙,2")
        let d=try RowStackTests.csv(f,"Y","单号,商品,值\n甲,乙-丙,2\n甲-乙,丙,1")
        let same=try RowBook.read([c,d])
        o.key="单号";o.criteria=[.init(left:"商品",right:"商品")]
        try expect(try RowReport.make(same,same.grids.map(RowPick.init),o).same==2,"不以分隔符拼接多列编号")
        print("OK  composite joins, disjoint key labels, wide and compact diffs, three criteria, collisions and duplicate guard")
    }
}
