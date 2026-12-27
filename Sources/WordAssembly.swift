import Foundation

/// Build an editable DOCX, keeping each original's section geometry. Rebuild
/// only relationships actually referenced by the selected chapters, including
/// drawings inside headers. Never attach a whole source document as altChunk.
final class WordAssembly {
    private static let mime="application/vnd.openxmlformats-officedocument.wordprocessingml."
    private static let main="word/document.xml"
    private let output=OPCOutput()
    private let document=PartXML("w:document",WordParts.namespaces)
    private let body=PartXML("w:body")
    private let settings=PartXML("w:settings",WordParts.namespaces)
    private let format=WordFormatting()
    private let notes=WordNotes()
    private var links=[OfficeLink]()
    private var ancillaryLinks=[String:[OfficeLink]]()
    private var count=0,drawings=0,pictures=0,stories=0,bookmarks=0
    private var previous=Set<String>(),emptyStories=[String:String]()
    private var reservedNames=Set<String>()
    private var images=[String:String]()
    private var bodyCount=0
    private var alternating=false

    func append(_ piece:WordParts.Piece,source doc:WordParts,final:Bool) throws {
        try Task.checkCancellation()
        count+=1
        images=[:]
        try document.mergeNamespaces(doc.root)
        if count==1 { try copySettings(doc) }
        let fragment=PartXML("w:body",[:],piece.blocks.map { $0.copy() })
        if piece.blocks.last?.first("w:pPr")?.first("w:sectPr") === piece.section {
            fragment.children.last?.first("w:pPr")?.remove(["w:sectPr"])
        }
        let last=piece.section.copy()
        fragment.children.append(last)
        prepareHeaders(doc,fragment:fragment)
        let stories=try notes.select(doc,body:fragment)
        let assets=OfficeResources(doc.input,output:output,ordinal:count)
        let map=try format.importFrom(doc,index:count,content:[fragment]+stories.map(\.tree))
        try map.adjust(fragment,includeDefaults:count>1)
        try remapIDs(fragment)
        try rewrite(fragment,from:doc.input.main,to:Self.main,source:doc.input,format:map,assets:assets)
        for story in stories {
            try map.adjust(story.tree,includeDefaults:count>1)
            try remapIDs(story.tree)
            try rewrite(story.tree,from:story.originalPath,to:story.path,source:doc.input,format:map,assets:assets)
        }
        let sections=fragment.descendants("w:sectPr")
        try scopeHeaders(sections)
        if count>1,let first=sections.first {
            // Ensure the next document starts on a new page, including a
            // document whose original first section is continuous.
            if let marker=first.first("w:type") { marker["w:val"]="nextPage" }
        }
        fragment.children.removeLast()
        if !final {
            if let end=fragment.children.last,end.name=="w:p",end.first("w:pPr")?.first("w:sectPr")==nil {
                // Word processors may collapse spacing across a section
                // break. Keep the next heading's own space-before intact.
                let props=end.ensure("w:pPr",first:true)
                let spacing=props.first("w:spacing") ?? PartXML("w:spacing")
                if props.first("w:spacing")==nil {
                    props.insert(spacing,before:["w:ind","w:contextualSpacing","w:mirrorIndents","w:suppressOverlap",
                        "w:jc","w:textDirection","w:textAlignment","w:textboxTightWrap","w:outlineLvl","w:divId",
                        "w:cnfStyle","w:rPr","w:sectPr","w:pPrChange"])
                }
                spacing["w:after"]="0"
                spacing["w:afterLines"]=nil
                spacing["w:afterAutospacing"]="0"
                props.children.append(last)
            } else {
                let spacing=PartXML("w:spacing",["w:before":"0","w:after":"0","w:line":"1","w:lineRule":"exact"])
                fragment.children.append(PartXML("w:p",[:],[PartXML("w:pPr",[:],[spacing,last])]))
            }
        } else { fragment.children.append(last) }
        fragment.visit { _ in bodyCount+=1 }
        guard bodyCount<=380_000 else { throw DeskError("正文内容过多，请分批合并。") }
        body.children.append(contentsOf:fragment.children)
    }

    private func reference(_ type:String,_ path:String) -> String {
        let id="rId\(links.count+1)"
        links.append(OfficeLink(id,type,OfficeLink.relative(path,to:Self.main)))
        return id
    }

    private func copySettings(_ doc:WordParts) throws {
        if let source=doc.settings {
            try settings.mergeNamespaces(source)
            let retained=["w:mirrorMargins","w:defaultTabStop","w:evenAndOddHeaders","w:characterSpacingControl",
                          "w:footnotePr","w:endnotePr","w:compat","w:themeFontLang","w:clrSchemeMapping",
                          "w:decimalSymbol","w:listSeparator"]
            settings.children=retained.compactMap { source.first($0)?.copy() }
            for kind in ["w:footnote","w:endnote"] { settings.first(kind+"Pr")?.remove([kind]) }
        }
        for (role,destination) in [("theme","word/theme/theme1.xml"),("fontTable","word/fontTable.xml")] {
            if let source=try doc.input.path(role) {
                let input=doc.input
                let related=try input.links(source)
                guard related.isEmpty else { throw DeskError("无法保留文档中的嵌入字体或主题资源。") }
                _=reference(role,destination)
                try output.add(destination,type:input.type(source)) { try input.package.read(source) }
            }
        }
    }

    /// The odd/even switch is global to a document. If any input enables
    /// it, explicitly reuse the normal header on both sides for the
    /// ordinary sections. Never activate a hidden, unused even header.
    private func prepareHeaders(_ doc:WordParts,fragment:PartXML) {
        let switchNode=doc.settings?.first("w:evenAndOddHeaders")
        let on=switchNode != nil && !["0","off","false"].contains(switchNode?["w:val"] ?? "1")
        func mirror(_ tree:PartXML) {
            for section in tree.descendants("w:sectPr") {
                section.children.removeAll { WordParts.references.contains($0.name) && $0["w:type"]=="even" }
                let ordinary=section.children.filter {
                    WordParts.references.contains($0.name) && ($0["w:type"] ?? "default")=="default"
                }
                if alternating {
                    for item in ordinary {
                        let even=item.copy()
                        even["w:type"]="even"
                        section.children.insert(even,at:0)
                    }
                }
            }
        }
        if on,!alternating {
            alternating=true
            if settings.first("w:evenAndOddHeaders")==nil {
                settings.insert(PartXML("w:evenAndOddHeaders"),before:["w:characterSpacingControl","w:footnotePr","w:endnotePr",
                    "w:compat","w:themeFontLang","w:clrSchemeMapping","w:decimalSymbol","w:listSeparator"])
            } else { settings.first("w:evenAndOddHeaders")?["w:val"]="1" }
            mirror(body)
            for key in Array(previous) where key.hasSuffix("-default") {
                previous.insert(String(key.dropLast(7))+"even")
            }
        }
        if !on { mirror(fragment) }
    }

    /// An omitted header or footer inherits from the previous section.
    /// Explicitly link to an empty part at a document boundary to stop
    /// headers from one original appearing in a later unrelated original.
    private func scopeHeaders(_ sections:[PartXML]) throws {
        for section in sections {
            var supplied=Set<String>()
            for link in section.children where WordParts.references.contains(link.name) {
                supplied.insert(link.name+"-"+(link["w:type"] ?? "default"))
            }
            for key in previous.subtracting(supplied).sorted() {
                let kind=key.hasPrefix("w:header") ? "header" : "footer"
                let which=String(key.split(separator:"-").last!)
                if emptyStories[kind]==nil {
                    let path="word/"+kind+"Empty.xml"
                    let root=PartXML(kind=="header" ? "w:hdr" : "w:ftr",WordParts.namespaces,[PartXML("w:p")])
                    try output.add(path,type:Self.mime+kind+"+xml",xml:root)
                    emptyStories[kind]=reference(kind,path)
                }
                let attrs=["w:type":which,"r:id":emptyStories[kind]!]
                section.children.insert(PartXML("w:"+kind+"Reference",attrs),at:0)
            }
            previous=supplied
        }
    }

    private func remapIDs(_ tree:PartXML) throws {
        var bookmarkIDs=[String:String](),names=[String:String]()
        for mark in tree.descendants("w:bookmarkStart") {
            guard let id=mark["w:id"],let name=mark["w:name"],bookmarkIDs[id]==nil else {
                throw DeskError("文档书签编号无效或重复。")
            }
            bookmarks+=1
            bookmarkIDs[id]=String(bookmarks)
            var label=name
            if reservedNames.contains(label.lowercased()) { label="FT\(bookmarks)_"+String(name.prefix(24)) }
            while !reservedNames.insert(label.lowercased()).inserted { label+="x" }
            names[name]=label
            mark["w:name"]=label
        }
        var ends=Set<String>()
        try tree.visit { node in
            if node.name=="wp:docPr" {
                drawings+=1
                node["id"]=String(drawings)
            }
            if node.name=="w:bookmarkStart" || node.name=="w:bookmarkEnd" {
                guard let key=node["w:id"],let mapped=bookmarkIDs[key] else {
                    throw DeskError("拆分位置跨越书签，无法完整保留。")
                }
                node["w:id"]=mapped
                if node.name=="w:bookmarkEnd" { ends.insert(key) }
            }
            // Volatile editing-session ids cannot be copied across sources.
            if tree.name != "w:comments",node["w14:paraId"] != nil { node["w14:paraId"]=nil }
            for attr in ["w14:textId","wp14:anchorId","wp14:editId"] where node[attr] != nil { node[attr]=nil }
        }
        guard ends==Set(bookmarkIDs.keys) else { throw DeskError("拆分位置跨越书签，无法完整保留。") }
        try WordFields.rewrite(tree,names:names)
    }

    private func rewrite(_ root:PartXML,from old:String,to new:String,source:OfficeSource,format:WordFormatting.Map,
                         assets:OfficeResources) throws {
        let original=try source.links(old)
        let references=Dictionary(uniqueKeysWithValues:original.map { ($0.id,$0) })
        var replacements=[String:String]()
        var local=ancillaryLinks[new] ?? []
        let main=new==Self.main
        try root.visit { node in
            for attr in node.attrs.keys.sorted() where attr.hasPrefix("r:") || attr=="o:relid" {
                guard let id=node[attr],!id.isEmpty else { continue }
                if let previous=replacements[id] { node[attr]=previous; continue }
                guard let link=references[id] else { throw DeskError("找不到图片、链接或页眉页脚对应的内容。") }
                let next=main ? "rId\(links.count+1)" : "rId\(local.count+1)"
                let result:OfficeLink
                switch link.role {
                case "image":
                    let path=try link.path(in:old)
                    let target=try picture(source,path:path)
                    result=OfficeLink(next,"image",OfficeLink.relative(target,to:new))
                case "hyperlink": result=try link.hyperlink(next)
                case "chart","chartEx","diagramData","diagramLayout","diagramDrawing","diagramQuickStyle","diagramColors":
                    result=try assets.redirect(link,from:old,to:new,id:next)
                case "header","footer":
                    guard main else { throw DeskError("页眉或页脚包含不支持的嵌套引用。") }
                    let path=try link.path(in:old)
                    let section=try source.xml(path,expect:link.role=="header" ? "w:hdr" : "w:ftr")
                    try WordParts.validate(section,allowNotes:false,allowComments:false)
                    stories+=1
                    let target="word/\(link.role)\(stories).xml"
                    try format.adjust(section,includeDefaults:count>1)
                    try remapIDs(section)
                    try rewrite(section,from:path,to:target,source:source,format:format,assets:assets)
                    try output.add(target,type:Self.mime+link.role+"+xml",xml:section)
                    result=OfficeLink(next,link.role,OfficeLink.relative(target,to:new))
                default: throw DeskError("暂不支持文档中的特殊链接或嵌入对象。")
                }
                if main { links.append(result) } else { local.append(result) }
                node[attr]=next
                replacements[id]=next
            }
        }
        if !main,!local.isEmpty { ancillaryLinks[new]=local }
    }

    private func picture(_ input:OfficeSource,path:String) throws -> String {
        if let reused=images[path] { return reused }
        let ext=(path as NSString).pathExtension.lowercased()
        let type=try input.type(path)
        guard type.lowercased().hasPrefix("image/"),path.hasPrefix("word/media/"),
              (try input.links(path)).isEmpty,ext.utf8.count<=10,!ext.isEmpty else {
            throw DeskError("不支持链接在外部的图片或特殊媒体。")
        }
        pictures+=1
        let target="word/media/image\(pictures)."+ext
        try output.add(target,type:type) { try input.package.read(path) }
        images[path]=target
        return target
    }

    func save(to target:URL) throws {
        guard count>=1,body.children.last?.name=="w:sectPr" else { throw DeskError("文档分节信息不完整。") }
        try output.relate("",[OfficeLink("rId1","officeDocument",Self.main)])
        for path in ancillaryLinks.keys.sorted() { try output.relate(path,ancillaryLinks[path]!) }
        try notes.save(output,settings:settings) { _=self.reference($0,$1) }
        document.children=[body]
        try output.add(Self.main,type:Self.mime+"document.main+xml",xml:document)
        if !format.styles.children.isEmpty {
            _=reference("styles","word/styles.xml")
            try output.add("word/styles.xml",type:Self.mime+"styles+xml",xml:format.styles)
        }
        if !format.numbering.children.isEmpty || !format.instances.isEmpty {
            format.numbering.children+=format.instances
            _=reference("numbering","word/numbering.xml")
            try output.add("word/numbering.xml",type:Self.mime+"numbering+xml",xml:format.numbering)
        }
        if !settings.children.isEmpty {
            _=reference("settings","word/settings.xml")
            try output.add("word/settings.xml",type:Self.mime+"settings+xml",xml:settings)
        }
        try output.relate(Self.main,links)
        try output.write(to:target)
    }
}
