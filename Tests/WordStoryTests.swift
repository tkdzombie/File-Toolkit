import Foundation
import PDFKit

enum WordStoryTests {
    static func make(_ url:URL,_ label:String,_ ordinal:Int) throws {
        let w=AssemblyTests.w, r=AssemblyTests.r, rel=OfficeLink.ns, w14="http://schemas.microsoft.com/office/word/2010/wordml"
        try OfficeWriter.package(url,main:"word/document.xml") { p in
            try p.links("word/_rels/document.xml.rels",[("footnotes","footnotes.xml"),("endnotes","endnotes.xml"),("comments","comments.xml")])
            try p.xml("word/document.xml","""
            <w:document xmlns:w="\(w)"><w:body>
            <w:p><w:pPr><w:outlineLvl w:val="0"/></w:pPr><w:r><w:t>\(label)</w:t></w:r></w:p>
            <w:p><w:commentRangeStart w:id="5"/><w:r><w:t>Item \(label)</w:t></w:r><w:commentRangeEnd w:id="5"/>
              <w:r><w:commentReference w:id="5"/></w:r>
              <w:r><w:footnoteReference w:id="5"/></w:r><w:r><w:endnoteReference w:id="5"/></w:r>
            </w:p><w:sectPr/></w:body></w:document>
            """,type:"wordprocessingml.document.main")
            for kind in ["footnote","endnote"] {
                try p.xml("word/\(kind)s.xml","""
                <w:\(kind)s xmlns:w="\(w)" xmlns:r="\(r)">
                  <w:\(kind) w:id="\(ordinal-1)" w:type="separator"><w:p><w:r><w:separator/></w:r></w:p></w:\(kind)>
                  <w:\(kind) w:id="\(ordinal)" w:type="continuationSeparator"><w:p><w:r><w:continuationSeparator/></w:r></w:p></w:\(kind)>
                  <w:\(kind) w:id="5"><w:p><w:r><w:\(kind)Ref/></w:r>
                    <w:hyperlink r:id="rId1"><w:r><w:t>\(kind) \(label)</w:t></w:r></w:hyperlink></w:p></w:\(kind)>
                  <w:\(kind) w:id="8"><w:p><w:r><w:t>ORPHAN</w:t></w:r></w:p></w:\(kind)>
                </w:\(kind)s>
                """,type:"wordprocessingml.\(kind)s")
                try p.xml("word/_rels/\(kind)s.xml.rels","""
                <Relationships xmlns="\(rel)"><Relationship Id="rId1" Type="\(r)/hyperlink"
                  Target="https://example.com/\(label)" TargetMode="External"/></Relationships>
                """)
            }
            try p.xml("word/comments.xml","""
            <w:comments xmlns:w="\(w)" xmlns:w14="\(w14)">
              <w:comment w:id="5" w:author="Reviewer"><w:p w14:paraId="00000001"><w:r><w:t>Ask \(label)</w:t></w:r></w:p></w:comment>
              <w:comment w:id="8" w:author="Other"><w:p w14:paraId="00000002"><w:r><w:t>ORPHAN</w:t></w:r></w:p></w:comment>
            </w:comments>
            """,type:"wordprocessingml.comments")
        }
    }
    static func run() throws {
        let files=try TestFiles()
        defer { files.clean() }
        let first=files("one.docx"),second=files("two.docx"),merged=files("both.docx")
        try make(first,"One",0)
        try make(second,"Two",1)
        try OfficeAssembly.merge([first,second],to:merged)
        func inspect(_ path:URL,names:[String]) throws {
            let book=try WordParts(path)
            for word in ["footnote","endnote","comment"] {
                let tag="w:"+word, name="word/"+word+"s.xml"
                let sheet=try book.input.xml(name)
                let regular=sheet.children.filter { ($0["w:type"] ?? "normal")=="normal" }
                let ids=regular.compactMap { $0["w:id"] }
                let references=book.root.descendants(tag+"Reference").compactMap { $0["w:id"] }
                try expect(ids==references && ids.count==names.count && Set(ids).count==names.count,"注释编号、引用对应且无重复")
                let messages=regular.map { $0.descendants("w:t").map(\.text).joined() }
                for (text,label) in zip(messages,names) {
                    try expect(text.contains(label) && !text.contains("ORPHAN"),"仅保留选中范围引用的注释")
                }
                if word=="comment" {
                    for mark in ["RangeStart","RangeEnd"] {
                        try expect(book.root.descendants(tag+mark).compactMap { $0["w:id"] }==ids,"批注锚点与正文对应")
                    }
                } else {
                    let lines=sheet.children.filter { $0["w:type"] != nil && $0["w:type"] != "normal" }
                    try expect(lines.count==2 && Set(lines.compactMap { $0["w:id"] }).isDisjoint(with:ids),"每类注释只需一套分隔线")
                    let related=try book.input.links(name)
                    try expect(related.map(\.target)==names.map { "https://example.com/"+$0 } &&
                               sheet.descendants("w:hyperlink").compactMap { $0["r:id"] }==related.map(\.id),
                               "每段注释的链接保留且不冲突")
                    let prefs=book.settings?.first(tag+"Pr")?.elements(tag)
                    try expect(prefs?.compactMap { $0["w:id"] }==lines.compactMap { $0["w:id"] },"分隔线与设置引用对应")
                }
            }
        }
        try inspect(merged,names:["One","Two"])
        let split=try OfficeAssembly.split(merged,by:.sections,into:files("parts"))
        try expect(split.count==2,"按原分节拆解")
        try inspect(split[0],names:["One"])
        try inspect(split[1],names:["Two"])
        let pdf=files("both.pdf")
        try WordConverter.convert(merged,to:pdf)
        let text=PDFDocument(url:pdf)?.string ?? ""
        for flag in ["footnote One","footnote Two","endnote One","endnote Two"] {
            try expect(text.contains(flag),"排版时应能读到实际脚注和尾注 \(text)")
        }
        print("OK  Word footnotes, endnotes, scoped separators, comment ranges and linked content")
    }
}
