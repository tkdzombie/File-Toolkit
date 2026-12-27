import Foundation

enum AssemblyGuardTests {
    static func book(_ file:URL,year:Bool=false,protected:Bool=false,missing:Bool=false) throws {
        let ns=BookParts.ns
        try OfficeWriter.package(file,main:"xl/workbook.xml") { p in
            try p.xml("xl/workbook.xml","""
            <workbook xmlns="\(ns)" xmlns:r="\(OfficeWriter.rel)">
            <workbookPr date1904="\(year ? 1:0)"/>
            <sheets>
            <sheet name="A'区" sheetId="1" r:id="rId1"/>
            <sheet name="临时" sheetId="2" r:id="rId2" state="veryHidden"/>
            <sheet name="无关" sheetId="3" r:id="rId3"/>
            <sheet name="总账" sheetId="4" r:id="rId4"/>
            </sheets></workbook>
            """,type:"spreadsheetml.sheet.main")
            let formulas="""
            <row r="1"><c r="A1"><f t="shared" ref="A1:A2" si="7">'A''区'!A1</f><v>81</v></c>
             <c r="B1" t="str"><f>IF('A''区'!A1&gt;0," 正 ","负")</f><v> 正 </v></c></row>
            <row r="2"><c r="A2"><f t="shared" si="7"/>\(missing ? "":"<v>26</v>")</c>
             <c r="B2" t="b"><f>'A''区'!A1&gt;0</f><v>1</v></c></row>
            """
            let sheets=[
                #"<row r="1"><c r="A1"><v>81</v></c></row><row r="2"><c r="A2"><v>26</v></c></row>"#,
                #"<row r="1"><c r="B1" t="inlineStr"><is><t>未选定的临时数据</t></is></c></row>"#,
                #"<row r="1"><c r="A1"><v>3</v></c></row>"#,formulas
            ]
            try p.links("xl/_rels/workbook.xml.rels",(1...4).map { ("worksheet","worksheets/sheet\($0).xml") })
            for (i,content) in sheets.enumerated() {
                let lock=protected && i==0 ? #"<sheetProtection sheet="1"/>"# : ""
                try p.xml("xl/worksheets/sheet\(i+1).xml","""
                    <worksheet xmlns="\(ns)"><sheetData>\(content)</sheetData>\(lock)</worksheet>
                    """,type:"spreadsheetml.worksheet")
            }
        }
    }

    static func run() throws {
        let f=try TestFiles()
        defer { f.clean() }
        let source=f("账目.xlsx"),nocache=f("缺值.xlsx"),other=f("旧日期.xlsx"),lock=f("受限.xlsx")
        try book(source)
        try book(nocache,missing:true)
        try book(other,year:true)
        try book(lock,protected:true)
        let a=try BookParts(source),b=try BookParts(nocache)
        try expect(a.visible==[0,2,3],"隐藏工作表不占可见表号")
        try expect(try BookCheck.inspect(a,indices:[3])?.values==4,"共享单元格全数计入")
        try expect(try BookCheck.inspect(b,indices:[3])?.blocked==true,"任一共享公式没有值则停止")
        let output=try OfficeAssembly.split(source,by:.ranges("3+1,2"),into:f("组"))
        let group=try BookParts(output[0])
        try expect(try group.tabs.map(\.name)==["总账","A'区"] && group.worksheet(0).descendants("f").count==4,
                   "按可见序号重组，保留共享公式和含引号的表名")
        for name in group.input.package.names {
            let raw=try group.input.package.read(name)
            try expect(raw.range(of:Data("未选定的临时数据".utf8))==nil,"可见拆分不复制隐藏工作表内容")
        }
        let singles=try OfficeAssembly.split(source,by:.every(1),into:f("单独"),freeze:true)
        let totals=try BookParts(singles[2]).worksheet(0)
        try expect(totals.descendants("f").isEmpty && totals.descendants("v").map(\.text)==["81","26","1"] &&
                   totals.descendants("t").first?.text==" 正 " && totals.descendants("t").first?["xml:space"]=="preserve",
                   "跨表共享公式、真假值和保留空格的文本正确固定")
        let target=f("禁止发布.xlsx")
        for file in [other,lock] {
            try reject("日期系统冲突或表保护时停止整批") { try OfficeAssembly.merge([source,file],to:target) }
            try expect(!FileManager.default.fileExists(atPath:target.path),"不发布部分文档")
        }
        try OfficeAssembly.merge([source,source],to:f("双份.xlsx"))
        let combined=try BookParts(f("双份.xlsx"))
        try expect(try combined.tabs[5].state=="veryHidden" &&
                   combined.worksheet(7).descendants("f").first?.text=="'A''区 (2)'!A1","保留隐藏状态和引号")
        let data=try Data(contentsOf:source)
        try reject("超过 100 份在处理前退出") {
            try OfficeAssembly.merge(Array(repeating:source,count:101),to:target)
        }
        try reject("出错时原件变化不能发布") {
            try OfficeAssembly.merge([source,nocache],to:target) { i,_ in
                if i==2 { try? data.write(to:source,options:.atomic) }
            }
        }
        try expect(!FileManager.default.fileExists(atPath:target.path),"变化原件不产生结果")
        try reject("拒绝 DTD") { _=try PartXML.parse(Data("<!DOCTYPE t><t/>".utf8)) }
        var deep=PartXML("t")
        for _ in 1..<128 { deep=PartXML("t",[:],[deep]) }
        _=try PartXML.parse(deep.data())
        try reject("避免生成二次导入时超出嵌套限制的结果") { _=try PartXML("t",[:],[deep]).data() }
        try reject("超量拆分时停止") { _=try OfficeAssembly.Division.every(1).groups(501) }
        let title=OfficeAssembly.safeName("/../:*? |"+String(repeating:"⚙️中文",count:200))
        try expect(!title.contains("/") && title.utf8.count<=165,"序号和扩展名保留空间")
        print("OK  disjoint sheets, grouped formulas, escaped names, hidden tabs, protection, limits, XML and changed sources")
        if let path=ProcessInfo.processInfo.environment["TOOLKIT_OFFICE_FIXTURES"] {
            try otherWriters(URL(fileURLWithPath:path,isDirectory:true))
        }
    }

    /// Scripts/verify-office.py supplies a fresh folder of documents
    /// produced independently by python-docx, openpyxl and python-pptx.
    private static func otherWriters(_ dir:URL) throws {
        let count=Int(ProcessInfo.processInfo.environment["TOOLKIT_OFFICE_COUNT"] ?? "") ?? 0
        guard (2...100).contains(count) else { throw DeskError("外部样本数量应为 2 至 100。") }
        for ext in ["docx","xlsx","pptx"] {
            let begin=Date()
            let sources=(1...count).map { dir.appendingPathComponent("\($0)."+ext) }
            let result=dir.appendingPathComponent("combined."+ext)
            try OfficeAssembly.merge(sources,to:result)
            let mode:OfficeAssembly.Division=ext=="docx" ? .headings(1):.every(2)
            let pieces=try OfficeAssembly.split(result,by:mode,into:dir.appendingPathComponent(ext))
            try expect(pieces.count==count,"每份外部样本各拆出一组")
            print("OK  \(ext) \(count) → 1 → \(pieces.count)     \(String(format:"%.2f",Date().timeIntervalSince(begin)))s")
        }
    }
}
