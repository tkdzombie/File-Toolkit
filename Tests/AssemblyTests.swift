import AppKit
import PDFKit

enum AssemblyTests {
    static let w=OfficeWriter.base+"/wordprocessingml/2006/main"
    static let r=OfficeWriter.rel

    /// Use the same relationship, style and numbering ids for both documents.
    static func fixture(_ target:URL,title:String,color:String,landscape:Bool,photo:Data,header:Bool=true,
                        beforePicture:String="",extra:String="") throws {
        try OfficeWriter.package(target,main:"word/document.xml") { p in
            let orient=landscape ? #"w:w="16838" w:h="11906" w:orient="landscape""# : #"w:w="11906" w:h="16838""#
            var parts=[("styles","styles.xml"),("numbering","numbering.xml"),("image","media/picture.png")]
            if header {
                parts.append(("header","header1.xml"))
                try p.xml("word/header1.xml","""
                <w:hdr xmlns:w="\(w)"><w:p><w:r><w:t>HEADER \(title)</w:t></w:r></w:p></w:hdr>
                """,type:"wordprocessingml.header")
            }
            try p.links("word/_rels/document.xml.rels",parts)
            let head=header ? #"<w:headerReference w:type="default" r:id="rId4"/>"# : ""
            let a=OfficeWriter.drawing
            let b=OfficeWriter.base+"/drawingml/2006"
            try p.xml("word/document.xml","""
            <w:document xmlns:w="\(w)" xmlns:r="\(r)" xmlns:a="\(a)" xmlns:pic="\(b)/picture"
                        xmlns:wp="\(b)/wordprocessingDrawing"><w:body>
            <w:p><w:pPr><w:pStyle w:val="Heading1"/></w:pPr>
              <w:r><w:t>\(title)</w:t></w:r></w:p>
            <w:p><w:pPr><w:numPr><w:ilvl w:val="0"/><w:numId w:val="1"/></w:numPr></w:pPr>
              <w:r><w:rPr><w:b/></w:rPr><w:t xml:space="preserve"> Item \(title) &amp; 015 </w:t></w:r></w:p>
            <w:tbl><w:tblPr><w:tblW w:w="4800" w:type="dxa"/></w:tblPr>
              <w:tblGrid><w:gridCol w:w="4800"/></w:tblGrid><w:tr><w:tc>
              <w:tcPr><w:tcW w:w="4800" w:type="dxa"/></w:tcPr>
              <w:p><w:r><w:t>Table \(title)</w:t></w:r></w:p>
            </w:tc></w:tr></w:tbl>
            \(beforePicture)
            <w:p><w:pPr><w:spacing w:after="200"/></w:pPr><w:r><w:drawing><wp:inline><wp:extent cx="1371600" cy="914400"/>
              <wp:docPr id="1" name="Picture"/><a:graphic><a:graphicData uri="\(b)/picture">
              <pic:pic><pic:nvPicPr><pic:cNvPr id="1" name="Picture"/><pic:cNvPicPr/></pic:nvPicPr>
              <pic:blipFill><a:blip r:embed="rId3"/><a:stretch><a:fillRect/></a:stretch></pic:blipFill>
              <pic:spPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="1371600" cy="914400"/></a:xfrm>
              <a:prstGeom prst="rect"><a:avLst/></a:prstGeom></pic:spPr></pic:pic></a:graphicData></a:graphic>
            </wp:inline></w:drawing></w:r></w:p>
            \(extra)
            <w:sectPr>\(head)<w:pgSz \(orient)/><w:pgMar w:top="1440" w:right="1440" w:bottom="1440"
              w:left="1440" w:header="720" w:footer="720" w:gutter="0"/></w:sectPr>
            </w:body></w:document>
            """,type:"wordprocessingml.document.main")
            try p.xml("word/styles.xml","""
            <w:styles xmlns:w="\(w)">
              <w:style w:type="paragraph" w:default="1" w:styleId="Normal"><w:name w:val="Normal"/>
                <w:rPr><w:sz w:val="22"/></w:rPr></w:style>
              <w:style w:type="paragraph" w:styleId="Heading1"><w:name w:val="heading 1"/>
                <w:basedOn w:val="Normal"/><w:pPr><w:spacing w:before="480"/></w:pPr>
                <w:rPr><w:b/><w:color w:val="\(color)"/><w:sz w:val="36"/></w:rPr>
              </w:style>
              <w:style w:type="paragraph" w:styleId="Unused"><w:name w:val="Unused \(title)"/></w:style>
            </w:styles>
            """,type:"wordprocessingml.styles")
            try p.xml("word/numbering.xml","""
            <w:numbering xmlns:w="\(w)"><w:abstractNum w:abstractNumId="0"><w:lvl w:ilvl="0">
              <w:start w:val="1"/><w:numFmt w:val="decimal"/><w:lvlText w:val="%1."/><w:lvlJc w:val="left"/>
              <w:pPr><w:ind w:left="720" w:hanging="360"/></w:pPr></w:lvl></w:abstractNum>
              <w:num w:numId="1"><w:abstractNumId w:val="0"/></w:num>
              <w:num w:numId="2"><w:abstractNumId w:val="0"/></w:num></w:numbering>
            """,type:"wordprocessingml.numbering")
            try photo.write(to:p.file("word/media/picture.png"))
            try Data("UNUSED".utf8).write(to:p.file("word/media/orphan.png"))
        }
    }

    static func data(_ color:CGColor) throws -> Data {
        let c=CGContext(data:nil,width:240,height:160,bitsPerComponent:8,bytesPerRow:0,
                        space:CGColorSpace(name:CGColorSpace.sRGB)!,
                        bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.setFillColor(color)
        c.fill(.init(x:0,y:0,width:240,height:160))
        return try PhotoEngine.data(c.makeImage()!,codec:.png,dpi:96,quality:1)
    }
    static func sample(_ directory:URL) throws -> (URL,URL) {
        let a=directory.appendingPathComponent("A.docx"),b=directory.appendingPathComponent("B.docx")
        try fixture(a,title:"Alpha",color:"D91C42",landscape:false,photo:data(.init(red:1,green:0,blue:0,alpha:1)))
        try fixture(b,title:"Beta",color:"215BDC",landscape:true,photo:data(.init(red:0,green:0,blue:1,alpha:1)))
        return (a,b)
    }

    static func exportProofs(in directory:URL) throws {
        let desk=directory.appendingPathComponent("word-assembly")
        try FileManager.default.createDirectory(at:desk,withIntermediateDirectories:false)
        func file(_ name:String) -> URL { desk.appendingPathComponent(name) }
        let (a,b)=try sample(desk),combined=file("combined.docx")
        try OfficeAssembly.merge([a,b],to:combined)
        let chapters=try OfficeAssembly.split(combined,by:.headings(1),into:file("chapters"))
        let first=file("one.docx"),second=file("two.docx"),annotated=file("annotated.docx")
        try WordStoryTests.make(first,"One",0)
        try WordStoryTests.make(second,"Two",1)
        try OfficeAssembly.merge([first,second],to:annotated)
        let sections=try OfficeAssembly.split(annotated,by:.sections,into:file("sections"))
        let jobs=[a,b,combined,first,second,annotated]+chapters+sections
        try WordConverter.convert(jobs.map {
            WordConverter.Conversion(source:$0,target:$0.deletingPathExtension().appendingPathExtension("pdf"))
        })
    }

    static func run() throws {
        let f=try TestFiles()
        defer { f.clean() }
        let (a,b)=try sample(f.root)
        let before=try [a,b].map { try Data(contentsOf:$0) }
        let target=f("AB.docx")
        try OfficeAssembly.merge([a,b],to:target)
        let combined=try OfficeParts(target)
        let art=try combined.connectedImages()
        try expect(art.count==2 && combined.images.count==2,"原有图像 ID 冲突时独立保留，不带未引用图片")
        try expect(try combined.package.read(art[0])==OPCArchive(a).read("word/media/picture.png") &&
                   combined.package.read(art[1])==OPCArchive(b).read("word/media/picture.png"),"两张图片原样保存")
        let body=String(decoding:try combined.package.read(combined.main),as:UTF8.self)
        try expect(body.contains("Alpha") && body.contains("Beta") && body.contains("landscape") &&
                   body.components(separatedBy:"<w:sectPr").count==3,"合并后的正文和分节纸张设置")
        let check=try WordParts(target)
        let tail=check.blocks.compactMap { $0.first("w:pPr") }.first { $0.first("w:sectPr") != nil }
        try expect(tail?.first("w:spacing")?["w:after"]=="0","分节处不可留下会冲抵下一篇标题段前距的空白")
        try expect(check.styles?.elements("w:style").count==4 && check.numbering?.elements("w:num").count==2,
                   "仅复制实际引用的样式和列表")
        let output=f("AB.pdf")
        try WordConverter.convert(target,to:output)
        guard let pdf=PDFDocument(url:output),pdf.pageCount==2 else { throw DeskError("合并文档未得到两页") }
        for (i,name) in ["Alpha","Beta"].enumerated() {
            let page=pdf.page(at:i)!
            let size=page.bounds(for:.cropBox)
            let text=page.string ?? ""
            try expect((size.width>size.height)==(i==1) && text.contains("HEADER \(name)") && text.contains("Table \(name)"),
                       "每一节保留独立页眉与方向 \(i) \(size) \(text)")
        }
        let standAlone=f("B-only.pdf")
        try WordConverter.convert(b,to:standAlone)
        guard let second=PDFDocument(url:standAlone),let firstPage=second.page(at:0),let secondPage=pdf.page(at:1),
              let old=second.findString("Table Beta",withOptions:[]).first?.bounds(for:firstPage),
              let now=pdf.findString("Table Beta",withOptions:[]).first?.bounds(for:secondPage) else {
            throw DeskError("无法定位合并前后表格文字")
        }
        try expect(abs(old.minY-now.minY)<0.25,"前一篇的末段段后距不得抵消下一篇的标题段前距 \(old) \(now)")
        let pieces=try OfficeAssembly.split(target,by:.headings(1),into:f("pieces"))
        try expect(pieces.count==2,"按一级标题拆分合并后的文档")
        for (i,piece) in pieces.enumerated() {
            let part=try OfficeParts(piece)
            try expect(try WordParts(piece).numbering?.elements("w:num").count==1,"拆分后不携带其他章节列表")
            let text=String(decoding:try part.package.read(part.main),as:UTF8.self)
            let names=["Alpha","Beta"]
            try expect(try text.contains(names[i]) && !text.contains(names[1-i]) && part.images.count==1 &&
                       part.connectedImages().count==1,"章节保留对应的唯一图片和正文")
            for path in part.package.names where path.hasSuffix(".xml") {
                let xml=String(decoding:try part.package.read(path),as:UTF8.self)
                try expect(!xml.contains("HEADER \(names[1-i])"),"拆分后不夹带其他章节页眉")
            }
        }
        try expect(try [a,b].map { try Data(contentsOf:$0) }==before,"合并和拆分不改写原件")
        try reject("拒绝覆盖目标文件") { try OfficeAssembly.merge([a,b],to:a) }
        print("OK  native editable Word assembly, separate sheet geometry, headers, pictures, lists and heading split")
    }
}
