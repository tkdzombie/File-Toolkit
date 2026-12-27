import Foundation

enum BookAssemblyTests {
    static let ns=OfficeWriter.base+"/spreadsheetml/2006/main"
    static func sample(_ file:URL,key:String,color:String,amount:Int,omitCache:Bool=false,hidden:Bool=false) throws {
        try OfficeWriter.package(file,main:"xl/workbook.xml") { p in
            let state=hidden ? #" state="hidden""# : ""
            let total=omitCache ? "" : "<v>\(amount*2)</v>"
            let unit=color=="FF2175BD" ? "0.00" : "0.000"
            try p.xml("xl/workbook.xml","""
            <workbook xmlns="\(ns)" xmlns:r="\(OfficeWriter.rel)">
                <sheets><sheet name="收款 明细" sheetId="5" r:id="rId1"\(state)/>
                <sheet name="汇总" sheetId="9" r:id="rId2"/></sheets>
                <definedNames>
                 <definedName name="Rate">\(amount)</definedName>
                 <definedName name="_xlnm.Print_Area" localSheetId="0">'收款 明细'!$A$1:$B$3</definedName>
                </definedNames>
            </workbook>
            """,type:"spreadsheetml.sheet.main")
            try p.links("xl/_rels/workbook.xml.rels",[("worksheet","worksheets/sheet5.xml"),
                                                     ("worksheet","worksheets/sheet9.xml"),
                                                     ("sharedStrings","sharedStrings.xml"),("styles","styles.xml")])
            try p.xml("xl/sharedStrings.xml","""
            <sst xmlns="\(ns)" count="3" uniqueCount="3">
              <si><t>00\(key)</t></si><si><r><rPr><b/></rPr><t>汇总\(key)</t></r></si><si><t>PRIVATE \(key)</t></si>
            </sst>
            """,type:"spreadsheetml.sharedStrings")
            try p.xml("xl/styles.xml","""
            <styleSheet xmlns="\(ns)">
             <numFmts count="1"><numFmt numFmtId="164" formatCode="\(unit)"/></numFmts>
             <fonts count="2"><font><sz val="11"/><name val="Calibri"/></font>
             <font><b/><sz val="14"/><color rgb="\(color)"/><name val="Arial"/></font></fonts>
             <fills count="2"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill></fills>
             <borders count="1"><border><left/><right/><top/><bottom/><diagonal/></border></borders>
             <cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>
             <cellXfs count="2"><xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/>
             <xf numFmtId="164" fontId="1" fillId="0" borderId="0" xfId="0" applyFont="1" applyNumberFormat="1"/></cellXfs>
             <cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles>
            </styleSheet>
            """,type:"spreadsheetml.styles")
            try p.xml("xl/worksheets/sheet5.xml","""
            <worksheet xmlns="\(ns)"><cols><col min="1" max="2" width="18" customWidth="1"/></cols><sheetData>
              <row r="1"><c r="A1" t="s"><v>0</v></c><c r="B1" s="1"><v>\(amount)</v></c></row>
              <row r="2"><c r="B2" s="1"><f>SUM(B1,B1)</f><v>\(amount*2)</v></c></row>
              <row r="3"><c r="B3"><f>Rate*2</f><v>\(amount*2)</v></c></row>
             </sheetData><hyperlinks><hyperlink ref="A1" location="'收款 明细'!B2"/></hyperlinks></worksheet>
            """,type:"spreadsheetml.worksheet")
            try p.xml("xl/worksheets/sheet9.xml","""
            <worksheet xmlns="\(ns)"><sheetData>
              <row r="1"><c r="A1" t="s"><v>1</v></c>
                 <c r="B1" s="1"><f>'收款 明细'!B2</f>\(total)</c></row>
              <row r="2"><c r="A2" t="str"><f>IF(B1&gt;0,"收款 明细!B2","")</f><v>收款 明细!B2</v></c></row>
             </sheetData></worksheet>
            """,type:"spreadsheetml.worksheet")
        }
    }

    static func originals(_ directory:URL) throws -> [URL] {
        let x=directory.appendingPathComponent("first.xlsx"),y=directory.appendingPathComponent("second.xlsx")
        try sample(x,key:"060",color:"FF2175BD",amount:16)
        try sample(y,key:"078",color:"FFB12943",amount:42)
        return [x,y]
    }

    static func exportProofs(in directory:URL) throws {
        let dir=directory.appendingPathComponent("book-assembly")
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:false)
        let pair=try originals(dir),joined=dir.appendingPathComponent("joined.xlsx")
        try OfficeAssembly.merge(pair,to:joined)
        let grouped=try OfficeAssembly.split(joined,by:.every(2),into:dir.appendingPathComponent("pairs"))
        _=try OfficeAssembly.split(joined,by:.every(1),into:dir.appendingPathComponent("individual"),freeze:true)
        try WordConverter.convert((pair+[joined]+grouped).map {
            WordConverter.Conversion(source:$0,target:$0.deletingPathExtension().appendingPathExtension("pdf"))
        })
    }

    static func run() throws {
        let f=try TestFiles()
        defer { f.clean() }
        let books=try originals(f.root)
        let before=try books.map { try Data(contentsOf:$0) }
        let target=f("joined.xlsx")
        try OfficeAssembly.merge(books,to:target)
        let p=try OfficeSource(target)
        let workbook=try p.xml(p.main)
        let labels=workbook.descendants("sheet").compactMap { $0["name"] }
        try expect(labels==["收款 明细","汇总","收款 明细 (2)","汇总 (2)"],"同名工作表自动改名 \(labels)")
        let page=try p.xml("xl/worksheets/sheet4.xml")
        try expect(page.descendants("f").map(\.text)==["'收款 明细 (2)'!B2",#"IF(B1>0,"收款 明细!B2","")"#],
                   "跨工作表公式更新且不修改公式内的文本常量")
        let data=try p.xml("xl/worksheets/sheet3.xml")
        try expect(data.descendants("hyperlink").first?["location"]=="'收款 明细 (2)'!B2","内部链接与对应明细同步改名")
        let collected=try p.xml("xl/sharedStrings.xml").descendants("t").map(\.text)
        try expect(collected==["00060","汇总060","00078","汇总078"],"原有前导零、富文本与共享字符串过滤 \(collected)")
        let rates=workbook.descendants("definedName").filter { $0["name"]?.hasPrefix("Rate")==true }
        try expect(rates.map(\.text)==["16","42"] &&
                   data.descendants("f").last?.text==(rates.last?["name"] ?? "")+"*2","工作簿名称独立")
        let pairs=try OfficeAssembly.split(target,by:.every(2),into:f("pairs"))
        try expect(pairs.count==2,"保留互相引用的工作表组")
        try reject("拆分时不能无提示丢弃跨表公式") {
            _=try OfficeAssembly.split(target,by:.every(1),into:f("unsafe"))
        }
        try expect(!FileManager.default.fileExists(atPath:f("unsafe").path),"失败时移除之前的输出")
        let singles=try OfficeAssembly.split(target,by:.every(1),into:f("singles"),freeze:true)
        try expect(singles.count==4,"每张表单独另存")
        let fourth=try OfficeSource(singles[3])
        let summary=try fourth.xml("xl/worksheets/sheet1.xml")
        let total=summary.descendants("c").first { $0["r"]=="B1" }
        try expect(total?.first("v")?.text=="84" && total?.first("f")==nil && summary.descendants("f").count==1,
                   "只冻结引用未导出工作表的公式")
        try expect(try fourth.xml("xl/sharedStrings.xml").descendants("t").map(\.text)==["汇总078"],
                   "单独拆分后不携带其他工作表的共享文字")
        let blank=f("missing.xlsx")
        try sample(blank,key:"105",color:"FF2175BD",amount:27,omitCache:true)
        try reject("缺少缓存时绝不把跨表计算默认为零") {
            _=try OfficeAssembly.split(blank,by:.every(1),into:f("nocache"),freeze:true)
        }
        try expect(try books.map { try Data(contentsOf:$0) }==before,"不写原工作簿")
        print("OK  Excel styles, shared strings, defined names, print areas, cross-sheet links and explicit cached values")
    }
}
