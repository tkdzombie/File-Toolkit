import Foundation

/// Word stores the last section at the end of the body and previous
/// sections on their last paragraph. Keep the effective header/footer
/// relationships of the section containing each split boundary.
final class WordParts {
    static let w=OfficeWriter.base+"/wordprocessingml/2006/main"
    static let namespaces=["xmlns:w":w,"xmlns:r":OfficeWriter.rel]
    static let references:Set<String>=["w:headerReference","w:footerReference"]

    struct Piece {
        let blocks:[PartXML]
        let section:PartXML
        let title:String
    }
    let input:OfficeSource
    let root:PartXML
    let blocks:[PartXML]
    let lastSection:PartXML
    let styles:PartXML?
    let numbering:PartXML?
    let settings:PartXML?
    private var annotations=[String:(String,PartXML)]()
    private(set) var depths=[String:Int]()
    var all:Piece { Piece(blocks:blocks,section:lastSection,title:"") }

    init(_ file:URL) throws {
        try Task.checkCancellation()
        let input=try OfficeSource(file)
        let doc=try input.xml(input.main,expect:"w:document")
        guard doc["xmlns:w"]==Self.w,let body=doc.first("w:body"),
              body.elements("w:sectPr").count<=1,body.first("w:sectPr")==nil || body.children.last?.name=="w:sectPr" else {
            throw DeskError("无法定位 Word 文档正文。请先用 Word 另存为标准 DOCX。")
        }
        self.input=input
        root=doc
        blocks=body.children.filter { $0.name != "w:sectPr" }
        guard !blocks.isEmpty else { throw DeskError("“\(file.lastPathComponent)”没有可合并的正文。") }
        lastSection=body.first("w:sectPr") ?? PartXML("w:sectPr")
        styles=try input.path("styles").map { try input.xml($0,expect:"w:styles") }
        numbering=try input.path("numbering").map { try input.xml($0,expect:"w:numbering") }
        settings=try input.path("settings").map { try input.xml($0,expect:"w:settings") }
        if let protection=settings?.first("w:documentProtection"),!["false","off","0"].contains(protection["w:enforcement"] ?? "1") {
            throw DeskError("文档有编辑限制，不能直接拆分或合并。")
        }
        guard settings?.first("w:writeProtection")==nil else { throw DeskError("文档设置了写保护。") }
        try Self.validate(doc,allowNotes:true,allowComments:true)
        try resolveSections()
        try styleDepths()
    }

    func annotation(_ role:String,expect:String) throws -> (String,PartXML)? {
        if let cached=annotations[role] { return cached }
        guard let path=try input.path(role) else { return nil }
        let record=try input.xml(path,expect:expect)
        annotations[role]=(path,record)
        return (path,record)
    }

    static func validate(_ doc:PartXML,allowNotes:Bool,allowComments:Bool) throws {
        var memory=Set<String>()
        try doc.visit { node in
            switch node.name {
            case "w:ins","w:del","w:moveFrom","w:moveTo","w:sectPrChange","w:pPrChange","w:rPrChange","w:tblPrChange":
                throw DeskError("文档含有修订，请先在副本上处理修订。")
            case "w:altChunk","w:object","w:subDoc","w:control","w:dataBinding":
                throw DeskError("文档含链接内容、嵌入对象或数据绑定，无法完整保留。")
            case "w:footnoteReference","w:endnoteReference":
                if !allowNotes { throw DeskError("不支持嵌套在其他注释或页眉页脚里的脚注与尾注。") }
            case "w:commentReference","w:commentRangeStart","w:commentRangeEnd":
                if !allowComments { throw DeskError("暂不支持此位置的批注。") }
            case "w:bookmarkStart":
                if let name=node["w:name"],name != "_GoBack",!memory.insert(name).inserted {
                    throw DeskError("原稿有重名书签，无法可靠保留引用。")
                }
            default: break
            }
        }
    }

    private func resolveSections() throws {
        var current=[String:PartXML]()
        let sections=blocks.compactMap { $0.first("w:pPr")?.first("w:sectPr") } + [lastSection]
        for section in sections {
            var defined=Set<String>()
            for ref in section.children where Self.references.contains(ref.name) {
                let type=ref["w:type"] ?? "default"
                let key=ref.name+"-"+type
                guard defined.insert(key).inserted,["first","default","even"].contains(type),ref["r:id"] != nil else {
                    throw DeskError("分节的页眉页脚引用不完整。")
                }
                current[key]=ref
            }
            let inherited=current.keys.sorted().compactMap { defined.contains($0) ? nil : current[$0]?.copy() }
            section.children.insert(contentsOf:inherited,at:0)
        }
    }

    private func styleDepths() throws {
        var parents=[String:String](),seen=Set<String>()
        for style in styles?.elements("w:style") ?? [] where style["w:type"]=="paragraph" {
            guard let id=style["w:styleId"],seen.insert(id).inserted else { throw DeskError("段落样式编号重复或缺失。") }
            if let level=style.first("w:pPr")?.first("w:outlineLvl")?["w:val"].flatMap(Int.init) {
                depths[id]=(0...9).contains(level) ? level+1 : 10
            } else if let name=style.first("w:name")?["w:val"] ?? style["w:styleId"],let level=Self.guess(name) {
                depths[id]=level
            } else { parents[id]=style.first("w:basedOn")?["w:val"] }
        }
        for id in parents.keys {
            var tag=id
            for _ in 0..<32 {
                guard let parent=parents[tag] else { break }
                if let level=depths[parent] { depths[id]=level; break }
                tag=parent
            }
        }
    }
    private static func guess(_ name:String) -> Int? {
        let key=name.lowercased().replacingOccurrences(of:" ",with:"")
        for prefix in ["heading","标题","標題"] where key.hasPrefix(prefix) {
            if let level=Int(key.dropFirst(prefix.count)),(1...9).contains(level) { return level }
        }
        return nil
    }
    private func heading(_ block:PartXML,maxLevel:Int) -> String? {
        guard block.name=="w:p",let props=block.first("w:pPr") else { return nil }
        let direct=props.first("w:outlineLvl")?["w:val"].flatMap(Int.init)
        let style=props.first("w:pStyle")?["w:val"] ?? ""
        let level=direct.map { (0...9).contains($0) ? $0+1 : 10 } ?? depths[style] ?? Self.guess(style) ?? 10
        guard level>=1,level<=maxLevel else { return nil }
        let title=block.descendants("w:t").map(\.text).joined().trimmingCharacters(in:.whitespacesAndNewlines)
        return title.isEmpty ? nil : title
    }

    var suggested:OfficeAssembly.Division {
        if blocks.lazy.compactMap({ self.heading($0,maxLevel:1) }).prefix(2).count>=2 { return .headings(1) }
        if blocks.contains(where:{ $0.first("w:pPr")?.first("w:sectPr") != nil }) { return .sections }
        if blocks.contains(where:{ $0.first("w:pPr")?.first("w:pageBreakBefore") != nil ||
            $0.descendants("w:br").contains(where:{ $0["w:type"]=="page" }) }) { return .breaks }
        if blocks.lazy.compactMap({ self.heading($0,maxLevel:2) }).prefix(2).count>=2 { return .headings(2) }
        return .headings(1)
    }

    func divided(by division:OfficeAssembly.Division) throws -> [Piece] {
        var starts=[0],labels=[String](),elements=[PartXML]()
        func boundary() {
            if starts.last != elements.count { starts.append(elements.count) }
        }
        for block in blocks {
            try Task.checkCancellation()
            switch division {
            case .automatic,.every,.ranges: throw DeskError("Word 文档可按标题、分节或手动分页符拆分。")
            case .sections:
                elements.append(block)
                if block.first("w:pPr")?.first("w:sectPr") != nil { boundary() }
            case let .headings(n):
                guard (1...9).contains(n) else { throw DeskError("请选择标题级别。") }
                if let name=heading(block,maxLevel:n) {
                    if !labels.isEmpty { boundary() }
                    labels.append(name)
                }
                elements.append(block)
            case .breaks:
                var source=block
                if block.name=="w:p",let before=block.first("w:pPr")?.first("w:pageBreakBefore"),
                   !["false","0","off"].contains(before["w:val"] ?? "true") {
                    boundary()
                    source=block.copy()
                    source.first("w:pPr")?.remove(["w:pageBreakBefore"])
                }
                let segments=try Self.manualPages(source)
                for (i,part) in segments.enumerated() {
                    if i>0 { boundary() }
                    if let part { elements.append(part) }
                }
            }
        }
        if starts.last==elements.count { starts.removeLast() }
        guard starts.count>1 else {
            switch division {
            case .automatic,.every,.ranges: throw DeskError("Word 文档可按标题、分节或手动分页符拆分。")
            case .headings: throw DeskError("未找到两个符合条件的标题。请选择其他标题级别或分节拆分。")
            case .sections: throw DeskError("未找到分节符，可改按标题或手动分页符拆分。")
            case .breaks: throw DeskError("未找到手动分页符。自动换页的文档可按标题拆分，或转为 PDF 后按页拆分。")
            }
        }
        guard starts.count<=500 else { throw DeskError("拆分份数超过 500，请先分段处理。") }
        // Compute each ending section from the right, including a section
        // boundary in the last retained paragraph.
        var active=lastSection
        var result=[Piece]()
        for i in starts.indices.reversed() {
            let end=i+1<starts.count ? starts[i+1] : elements.count
            let part=Array(elements[starts[i]..<end])
            if let endSection=part.last?.first("w:pPr")?.first("w:sectPr") { active=endSection }
            let section=active
            for block in part.reversed() {
                if let mark=block.first("w:pPr")?.first("w:sectPr") { active=mark }
            }
            result.append(Piece(blocks:part,section:section,title:i<labels.count ? labels[i] : ""))
        }
        return result.reversed()
    }

    private static func manualPages(_ block:PartXML) throws -> [PartXML?] {
        let count=block.descendants("w:br").filter { $0["w:type"]=="page" }.count
        if count==0 { return [block] }
        let unsupported=DeskError("分页符位于表格、域或复杂区域内，无法按分页符拆分。")
        guard block.name=="w:p",count<=500,block.descendants("w:fldChar").isEmpty else { throw unsupported }
        var parts=[PartXML?]()
        var current=[PartXML]()
        func emit(last:Bool) {
            let props=block.first("w:pPr")?.copy()
            if !last { props?.remove(["w:sectPr"]) }
            if current.isEmpty && props?.first("w:sectPr")==nil { parts.append(nil) }
            else { parts.append(PartXML("w:p",block.attrs,[props].compactMap { $0 } + current)) }
            current.removeAll()
        }
        for run in block.children where run.name != "w:pPr" {
            if run.name != "w:r" { current.append(run); continue }
            var fragment=[PartXML]()
            func finishRun() {
                if !fragment.isEmpty {
                    let style=run.first("w:rPr").map { [$0] } ?? []
                    current.append(PartXML("w:r",run.attrs,style+fragment))
                    fragment.removeAll()
                }
            }
            for child in run.children where child.name != "w:rPr" {
                if child.name=="w:br",child["w:type"]=="page" { finishRun(); emit(last:false) }
                else { fragment.append(child) }
            }
            finishRun()
        }
        emit(last:true)
        guard parts.count==count+1 else { throw unsupported }
        return parts
    }
}
