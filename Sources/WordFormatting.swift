import Foundation

/// Style ids, numbering definitions and numbering instances are document
/// local. Reserve new ids before copying anything, including references from
/// a style to another style or to numbering defined later in the package.
final class WordFormatting {
    static let links:Set<String>=["w:pStyle","w:rStyle","w:tblStyle","w:basedOn","w:link",
                                  "w:next","w:styleLink","w:numStyleLink"]
    let styles=PartXML("w:styles",WordParts.namespaces)
    let numbering=PartXML("w:numbering",WordParts.namespaces)
    var instances=[PartXML]()
    private var usedStyles=Set<String>(),usedNames=Set<String>()
    private var abstracts=0

    struct Map {
        var styles=[String:String]()
        var numbers=[String:String]()
        var definitions=[String:String]()
        var paragraphs:String?
        var tables:String?
        func adjust(_ tree:PartXML,includeDefaults:Bool=false) throws {
            try tree.visit { item in
                if WordFormatting.links.contains(item.name),let id=item["w:val"],let new=styles[id] {
                    item["w:val"]=new
                } else if item.name=="w:numId",let id=item["w:val"],id != "0" {
                    guard let mapped=numbers[id] else { throw DeskError("编号列表引用了不存在的定义。") }
                    item["w:val"]=mapped
                } else if item.name=="w:abstractNumId",let id=item["w:val"] {
                    guard let mapped=definitions[id] else { throw DeskError("编号格式引用不完整。") }
                    item["w:val"]=mapped
                }
            }
            if includeDefaults {
                tree.visit { node in
                    let style:String?,property:String,tag:String
                    switch node.name {
                    case "w:p": style=paragraphs; property="w:pPr"; tag="w:pStyle"
                    case "w:tbl": style=tables; property="w:tblPr"; tag="w:tblStyle"
                    default: return
                    }
                    if let style,node.first(property)?.first(tag)==nil {
                        node.ensure(property,first:true).children.insert(PartXML(tag,["w:val":style]),at:0)
                    }
                }
            }
        }
    }

    /// Follow the style/numbering graph starting with the selected body,
    /// related stories and defaults. A template can contain hundreds of
    /// unused styles. Copying it into every chapter can exhaust Word's
    /// style limit on a modest batch of otherwise short documents.
    private enum Dependency:Hashable {
        case style(String),list(String),definition(String)
    }
    private func selection(_ doc:WordParts,content:[PartXML]) throws -> Set<Dependency> {
        var records=[Dependency:PartXML](),seen=Set<Dependency>(),todo=content
        for (parent,name,key,kind) in [
            (doc.styles,"w:style","w:styleId",Dependency.style),
            (doc.numbering,"w:num","w:numId",Dependency.list),
            (doc.numbering,"w:abstractNum","w:abstractNumId",Dependency.definition)
        ] {
            for node in parent?.elements(name) ?? [] {
                guard let id=node[key],!id.isEmpty,records[kind(id)]==nil else { throw DeskError("列表或样式编号重复、缺失。") }
                records[kind(id)]=node
                if let use=node["w:default"],!["0","false","off"].contains(use) {
                    seen.insert(kind(id))
                    todo.append(node)
                }
            }
        }
        if let defaults=doc.styles?.first("w:docDefaults") { todo.append(defaults) }
        let links=try doc.input.links(doc.input.main)
        let headers=Dictionary(uniqueKeysWithValues:links.map { ($0.id,$0) })
        var checked=Set<String>(),size=0
        func add(_ entry:Dependency) {
            if seen.insert(entry).inserted,let data=records[entry] { todo.append(data) }
        }
        while let node=todo.popLast() {
            try Task.checkCancellation()
            try node.visit { item in
                if let id=item["w:val"] {
                    if Self.links.contains(item.name) { add(.style(id)) }
                    else if item.name=="w:numId",id != "0" { add(.list(id)) }
                    else if item.name=="w:abstractNumId" { add(.definition(id)) }
                }
                if WordParts.references.contains(item.name),let rid=item["r:id"],checked.insert(rid).inserted,
                   let link=headers[rid],["header","footer"].contains(link.role) {
                    let path=try link.path(in:doc.input.main)
                    size+=doc.input.package.bytes(path) ?? 0
                    guard size<=32*1024*1024 else { throw DeskError("页眉和页脚的文本内容过大。") }
                    todo.append(try doc.input.xml(path))
                }
            }
        }
        return seen
    }

    func importFrom(_ doc:WordParts,index:Int,content:[PartXML]) throws -> Map {
        var map=Map()
        let needed=try selection(doc,content:content)
        let desc=doc.styles?.elements("w:style").filter { needed.contains(.style($0["w:styleId"] ?? "")) } ?? []
        let abstract=doc.numbering?.elements("w:abstractNum").filter { needed.contains(.definition($0["w:abstractNumId"] ?? "")) } ?? []
        let nums=doc.numbering?.elements("w:num").filter { needed.contains(.list($0["w:numId"] ?? "")) } ?? []
        let invalid=DeskError("文档中的样式或列表编号重复、缺失或数量过多。")
        guard usedStyles.count+desc.count<=4050,abstracts+abstract.count<=25_000,instances.count+nums.count<=50_000,
              doc.numbering?.first("w:numPicBullet")==nil else { throw invalid }
        if let styleRoot=doc.styles {
            try styles.mergeNamespaces(styleRoot)
            if index==1 {
                styles.children=styleRoot.children.filter { ["w:docDefaults","w:latentStyles"].contains($0.name) }.map { $0.copy() }
            }
        }
        if let nums=doc.numbering { try numbering.mergeNamespaces(nums) }
        for (i,node) in desc.enumerated() {
            guard let id=node["w:styleId"],!id.isEmpty,map.styles[id]==nil else { throw invalid }
            var new=id
            if usedStyles.contains(new.lowercased()) {
                new="FT\(index)_\(i+1)"
                while usedStyles.contains(new.lowercased()) { new+="x" }
            }
            map.styles[id]=new
            usedStyles.insert(new.lowercased())
            if index>1,let flag=node["w:default"],!["0","false","off"].contains(flag) {
                if node["w:type"]=="paragraph" { map.paragraphs=new }
                if node["w:type"]=="table" { map.tables=new }
            }
        }
        for item in abstract {
            guard let id=item["w:abstractNumId"],map.definitions[id]==nil else { throw invalid }
            map.definitions[id]=String(abstracts)
            abstracts+=1
        }
        for (i,item) in nums.enumerated() {
            guard let id=item["w:numId"],id != "0",map.numbers[id]==nil else { throw invalid }
            map.numbers[id]=String(instances.count+i+1)
        }
        if index==1,let defaults=styles.first("w:docDefaults") { try map.adjust(defaults) }
        for node in desc {
            let copy=node.copy()
            let id=node["w:styleId"]!
            copy["w:styleId"]=map.styles[id]
            if index>1 { copy["w:default"]=nil }
            if let label=copy.first("w:name"),let original=label["w:val"] {
                var value=original
                if usedNames.contains(value.lowercased()) {
                    value=String(original.prefix(100))+" (FT \(index))"
                    while usedNames.contains(value.lowercased()) { value+="+" }
                    label["w:val"]=value
                    copy.remove(["w:aliases"])
                }
                usedNames.insert(value.lowercased())
            }
            // A renamed built-in Heading style may no longer advertise
            // its level through its name. Make that level explicit.
            if index>1,let depth=doc.depths[id],depth<=9,copy.first("w:pPr")?.first("w:outlineLvl")==nil {
                let props=copy.first("w:pPr") ?? PartXML("w:pPr")
                if copy.first("w:pPr")==nil { copy.insert(props,before:["w:rPr","w:tblPr","w:trPr","w:tcPr","w:tblStylePr"]) }
                props.insert(PartXML("w:outlineLvl",["w:val":String(depth-1)]),before:["w:divId","w:cnfStyle"])
            }
            try map.adjust(copy)
            styles.children.append(copy)
        }
        for node in abstract {
            let copy=node.copy()
            let id=map.definitions[node["w:abstractNumId"]!]
            copy["w:abstractNumId"]=id
            copy.first("w:nsid")?["w:val"]=String(format:"%08X",Int(id!)!+1)
            try map.adjust(copy)
            numbering.children.append(copy)
        }
        for node in nums {
            let copy=node.copy()
            copy["w:numId"]=map.numbers[node["w:numId"]!]
            try map.adjust(copy)
            instances.append(copy)
        }
        return map
    }
}

extension PartXML {
    func mergeNamespaces(_ source:PartXML) throws {
        for (key,value) in source.attrs where key.hasPrefix("xmlns:") {
            guard self[key]==nil || self[key]==value else { throw DeskError("两个文件使用了冲突的 XML 命名空间。") }
            self[key]=value
        }
        if let flags=source["mc:Ignorable"] {
            let previous=self["mc:Ignorable"] ?? ""
            self["mc:Ignorable"]=Set((previous+" "+flags).split(separator:" ")).sorted().joined(separator:" ")
        }
    }
}
