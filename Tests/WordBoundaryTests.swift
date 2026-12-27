import Foundation

enum WordBoundaryTests {
    static let type="application/vnd.openxmlformats-officedocument.wordprocessingml."
    static func write(_ file:URL,_ body:String,settings:String="",header:String?=nil,even:String?=nil) throws {
        let p=OPCOutput()
        let w=AssemblyTests.w
        var rels=[OfficeLink]()
        var sect=""
        for (role,item) in [("default",header),("even",even)] {
            guard let item else { continue }
            let id="rId"+role,part=role+".xml"
            sect += #"<w:headerReference w:type="\#(role)" r:id="\#(id)"/>"#
            rels.append(OfficeLink(id,"header",part))
            let content=#"<w:hdr xmlns:w="\#(w)"><w:p><w:r><w:t>\#(item)</w:t></w:r></w:p></w:hdr>"#
            try p.add("word/"+part,type:type+"header+xml") { Data(content.utf8) }
        }
        if !settings.isEmpty {
            let content=#"<w:settings xmlns:w="\#(w)">\#(settings)</w:settings>"#
            try p.add("word/settings.xml",type:type+"settings+xml") { Data(content.utf8) }
            rels.append(OfficeLink("rId1","settings","settings.xml"))
        }
        let data=Data("""
        <w:document xmlns:w="\(w)" xmlns:r="\(AssemblyTests.r)"><w:body>
        \(body)<w:sectPr>\(sect)</w:sectPr></w:body></w:document>
        """.utf8)
        try p.add("word/document.xml",type:type+"document.main+xml") { data }
        try p.relate("",[OfficeLink("rId1","officeDocument","word/document.xml")])
        try p.relate("word/document.xml",rels)
        try p.write(to:file)
    }
    static func run() throws {
        let f=try TestFiles()
        defer { f.clean() }
        let a=f("manual.docx")
        try write(a,"""
        <w:p><w:r><w:rPr><w:i/></w:rPr><w:t>First</w:t><w:br w:type="page"/><w:t>Second</w:t></w:r></w:p>
        <w:p><w:pPr><w:pageBreakBefore/></w:pPr><w:r><w:t>Third</w:t></w:r></w:p>
        """)
        let cuts=try OfficeAssembly.split(a,by:.breaks,into:f("breaks"))
        try expect(cuts.count==3,"手动分页符与段前分页")
        for (i,file) in cuts.enumerated() {
            let part=try WordParts(file)
            try expect(part.root.descendants("w:t").map(\.text)==[["First","Second","Third"][i]] &&
                       part.root.descendants("w:pageBreakBefore").isEmpty && part.root.descendants("w:br").isEmpty &&
                       part.root.descendants("w:i").count==(i<2 ? 1:0),"分页处保留原始行内格式，移除分页符")
        }
        try reject("自动分页不可按标题拆分") { _=try OfficeAssembly.split(a,by:.headings(1),into:f("missing")) }
        let field="""
        <w:p><w:bookmarkStart w:id="7" w:name="Item"/><w:r><w:t>Book</w:t></w:r><w:bookmarkEnd w:id="7"/>
          <w:hyperlink w:anchor="Item"><w:r><w:t>Jump</w:t></w:r></w:hyperlink>
          <w:fldSimple w:instr=" REF Item \\h "><w:r><w:t>Book</w:t></w:r></w:fldSimple>
          <w:r><w:fldChar w:fldCharType="begin"/></w:r>
          <w:r><w:instrText> PAGEREF It</w:instrText></w:r><w:r><w:instrText>em \\h </w:instrText></w:r>
          <w:r><w:fldChar w:fldCharType="separate"/><w:t>1</w:t><w:fldChar w:fldCharType="end"/></w:r>
        </w:p>
        """
        let left=f("left.docx"),right=f("right.docx"),combo=f("combo.docx")
        try write(left,field,header:"A",even:"Hidden A")
        try write(right,field,settings:"<w:evenAndOddHeaders/>",header:"B",even:"Even B")
        try OfficeAssembly.merge([left,right],to:combo)
        let joined=try WordParts(combo)
        let marks=joined.root.descendants("w:bookmarkStart").compactMap { $0["w:name"] }
        try expect(marks.count==2 && marks[1] != marks[0] &&
                   marks==joined.root.descendants("w:hyperlink").compactMap { $0["w:anchor"] },"书签和跳转引用一同改名")
        for (paragraph,label) in zip(joined.blocks,marks) {
            let quick=paragraph.first("w:fldSimple")?["w:instr"]
            let complex=paragraph.descendants("w:instrText").map(\.text).joined()
            try expect(quick==" REF \(label) \\h " && complex==" PAGEREF \(label) \\h ","跨文件同名书签的简单域和跨行域引用正确 \(complex)")
        }
        try expect(joined.settings?.first("w:evenAndOddHeaders") != nil,"合并多份文档同时保留奇偶页不同与相同两种格式")
        let links=try joined.input.links(joined.input.main)
        let headers=try joined.root.descendants("w:sectPr").map { section -> [String:String] in
            var result=[String:String]()
            for ref in section.elements("w:headerReference") {
                guard let rel=links.first(where:{ $0.id==ref["r:id"] }) else { throw DeskError("缺少页眉") }
                let path=try rel.path(in:joined.input.main)
                result[ref["w:type"] ?? "default"]=try joined.input.xml(path).descendants("w:t").map(\.text).joined()
            }
            return result
        }
        try expect(headers==[["default":"A","even":"A"],["default":"B","even":"Even B"]],"未启用的偶数页页眉不能在合并后显示")
        for (i,sample) in [
            #"<w:p><w:r><w:fldChar w:fldCharType="begin"/><w:instrText>  INCLUDE</w:instrText><w:instrText>TEXT "linked.docx" </w:instrText><w:fldChar w:fldCharType="end"/></w:r></w:p>"#,
            #"<w:p><w:r><w:object/></w:r></w:p>"#,
            #"<w:p><w:ins><w:r><w:t>Old</w:t></w:r></w:ins></w:p>"#,
            #"<w:p><w:commentRangeStart w:id="4"/><w:r><w:t>Lost</w:t></w:r></w:p>"#,
            #"<w:p><w:r><w:fldChar w:fldCharType="begin"/><w:instrText>PAGE</w:instrText></w:r></w:p>"#
        ].enumerated() {
            let bad=f("bad\(i).docx"),out=f("fail\(i).docx")
            try write(bad,sample)
            try reject("必须拒绝不完整、浮动外链、修订或嵌入文档 \(i)") { try OfficeAssembly.merge([a,bad],to:out) }
            try expect(!FileManager.default.fileExists(atPath:out.path),"失败时不能发布半成品")
        }
        let locked=f("locked.docx")
        try write(locked,field,settings:#"<w:documentProtection w:edit="readOnly" w:enforcement="1"/>"#)
        try reject("不处理禁止编辑的文档") { try OfficeAssembly.merge([locked,a],to:f("restricted.docx")) }
        let spanning=f("spanning.docx")
        try write(spanning,#"<w:p><w:bookmarkStart w:id="1" w:name="A"/><w:r><w:t>Open</w:t><w:br w:type="page"/><w:t>Close</w:t></w:r><w:bookmarkEnd w:id="1"/></w:p>"#)
        try reject("跨分页边界的书签不能拆开") { _=try OfficeAssembly.split(spanning,by:.breaks,into:f("partial")) }
        try expect(!FileManager.default.fileExists(atPath:f("partial").path),"拆分原子性")
        print("OK  Word manual page breaks, bookmark fields, alternating headers, unsupported documents and rollback")
    }
}
