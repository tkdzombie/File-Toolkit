import Foundation

/// Workbook-level style pools. A cell's s index addresses a cellXf. That
/// record in turn addresses a number format, a font, a fill, a border,
/// and (optionally) a named style. Remap every level, not just the cell.
final class BookStyles {
    private static let order=["numFmts","fonts","fills","borders","cellStyleXfs","cellXfs","cellStyles","dxfs","tableStyles"]
    private let root=PartXML("styleSheet",["xmlns":BookParts.ns])
    private var pools=[String:PartXML]()
    private var codes=[String:String]()
    private var indexed=[String:[Data:Int]]()
    private var labels=Set<String>()
    private var customStyles=[String:Data]()
    private var palette:PartXML?
    private var theme:[String]?
    private var themeFonts:[String]?
    private var xmlSize=0

    private func pool(_ name:String) -> PartXML {
        if let pool=pools[name] { return pool }
        let pool=PartXML(name)
        pools[name]=pool
        return pool
    }

    private func put(_ item:PartXML,in name:String) throws -> Int {
        let key=try item.data()
        if let previous=indexed[name]?[key] { return previous }
        xmlSize+=key.count
        let group=pool(name),index=group.children.count
        guard xmlSize<=PartXML.byteLimit,index<65_000 else { throw DeskError("合并后的单元格格式过多。") }
        indexed[name,default:[:]][key]=index
        group.children.append(item)
        return index
    }

    private func number(_ code:String) throws -> String {
        if let id=codes[code] { return id }
        guard codes.count<64_000 else { throw DeskError("自定义数字格式过多。") }
        let id=String(164+codes.count)
        codes[code]=id
        let item=PartXML("numFmt",["numFmtId":id,"formatCode":code])
        _=try put(item,in:"numFmts")
        return id
    }

    private func styleName(_ xml:PartXML,index:Int) throws {
        guard let original=xml["name"] else { throw DeskError("单元格样式名称缺失。") }
        let group=pool("cellStyles")
        let key=original.lowercased()
        if labels.contains(key) {
            if group.children.contains(where:{ $0["name"]?.lowercased()==key && $0["xfId"]==String(index) }) { return }
            var n=2
            repeat {
                xml["name"]=String(original.prefix(200))+" (\(n))"
                n+=1
            } while labels.contains(xml["name"]!.lowercased())
            xml["builtinId"]=nil
            xml["customBuiltin"]=nil
        }
        labels.insert(xml["name"]!.lowercased())
        xml["xfId"]=String(index)
        _=try put(xml,in:"cellStyles")
    }

    private static func standard() -> PartXML {
        func list(_ tag:String,_ elements:[PartXML]) -> PartXML { PartXML(tag,[:],elements) }
        let font=list("font",[PartXML("sz",["val":"11"]),PartXML("name",["val":"Calibri"])])
        let fills=["none","gray125"].map { list("fill",[PartXML("patternFill",["patternType":$0])]) }
        let basic=["numFmtId":"0","fontId":"0","fillId":"0","borderId":"0"]
        let normal=PartXML("cellStyle",["name":"Normal","builtinId":"0","xfId":"0"])
        return list("styleSheet",[
            list("fonts",[font]),list("fills",fills),list("borders",[PartXML("border")]),
            list("cellStyleXfs",[PartXML("xf",basic)]),
            list("cellXfs",[PartXML("xf",basic.merging(["xfId":"0"]){ $1 })]),
            list("cellStyles",[normal])
        ])
    }

    final class Import {
        private let owner:BookStyles
        private var records=[String:[PartXML]]()
        private var numbers=[String:String]()
        private var mapped=[String:[Int:Int]]()
        private var named=[Int:[PartXML]]()
        private var customs=[String:PartXML]()
        private var colors=[String](),fonts=[String]()
        private var fixColors=false,fixFonts=false
        private let invalid=DeskError("工作簿中的样式、颜色或数字格式引用不完整。")

        init(_ doc:BookParts,into book:BookStyles,first:Bool) throws {
            owner=book
            let base=BookStyles.standard()
            let input=doc.styles ?? base
            try owner.root.mergeNamespaces(input)
            for name in BookStyles.order { records[name]=input.first(name)?.children ?? base.first(name)?.children ?? [] }
            if let themePath=try doc.input.path("theme") {
                let raw=try doc.input.xml(themePath)
                let scheme=raw.first("a:themeElements")
                let list=scheme?.first("a:clrScheme")
                colors=["lt1","dk1","lt2","dk2","accent1","accent2","accent3","accent4","accent5","accent6","hlink","folHlink"].map {
                    let tag=list?.first("a:"+$0)
                    return tag?.first("a:srgbClr")?["val"] ?? tag?.first("a:sysClr")?["lastClr"] ?? ""
                }
                fonts=["majorFont","minorFont"].map {
                    scheme?.first("a:fontScheme")?.first("a:"+$0)?.first("a:latin")?["typeface"] ?? ""
                }
            }
            if first {
                book.theme=colors
                book.themeFonts=fonts
                book.palette=input.first("colors")?.copy()
                if let tables=input.first("tableStyles") { book.pool("tableStyles").attrs=tables.attrs }
            }
            fixColors=book.theme != colors && !colors.isEmpty
            fixFonts=book.themeFonts != fonts && !fonts.isEmpty
            for item in records["numFmts"] ?? [] {
                guard let key=item["numFmtId"],let value=item["formatCode"],numbers[key]==nil else { throw invalid }
                numbers[key]=value
            }
            for item in records["cellStyles"] ?? [] {
                guard let i=item["xfId"].flatMap(Int.init) else { throw invalid }
                named[i,default:[]].append(item)
            }
            for item in records["tableStyles"] ?? [] {
                if let label=item["name"] { customs[label.lowercased()]=item }
            }
            if first {
                for name in ["fonts","fills","borders","cellStyleXfs","cellXfs"] {
                    _=try take(name,index:0)
                    if name=="fills" && (records[name]?.count ?? 0)>1 { _=try take(name,index:1) }
                }
            }
        }

        func applyColors(_ xml:PartXML) throws {
            guard fixColors || fixFonts else { return }
            try xml.visit { node in
                if fixColors,let i=node["theme"].flatMap(Int.init),
                   ["color","bgColor","fgColor","tabColor","rgbColor"].contains(node.name) {
                    guard colors.indices.contains(i),colors[i].count==6 else { throw invalid }
                    node["theme"]=nil
                    node["rgb"]="FF"+colors[i]
                }
                if fixFonts,["font","rPr"].contains(node.name),let scheme=node.first("scheme")?["val"],
                   ["major","minor"].contains(scheme) {
                    let name=fonts[scheme=="major" ? 0:1]
                    guard !name.isEmpty else { throw invalid }
                    node.remove(["scheme"])
                    node.ensure(node.name=="font" ? "name":"rFont",first:true)["val"]=name
                }
            }
        }

        private func number(_ key:String) throws -> String {
            if let code=numbers[key] { return try owner.number(code) }
            guard let id=Int(key),(0..<164).contains(id) else { throw invalid }
            return key
        }

        private func take(_ group:String,index:Int) throws -> Int {
            if let current=mapped[group]?[index] { return current }
            guard let items=records[group],items.indices.contains(index) else { throw invalid }
            let record=items[index].copy()
            if group=="cellXfs" || group=="cellStyleXfs" {
                for (name,attr) in [("fonts","fontId"),("fills","fillId"),("borders","borderId")] {
                    guard let id=Int(record[attr] ?? "0") else { throw invalid }
                    record[attr]=String(try take(name,index:id))
                }
                record["numFmtId"]=try number(record["numFmtId"] ?? "0")
                if group=="cellXfs",let raw=record["xfId"] {
                    guard let id=Int(raw) else { throw invalid }
                    record["xfId"]=String(try take("cellStyleXfs",index:id))
                }
            } else if group=="dxfs",let format=record.first("numFmt"),let code=format["formatCode"] {
                format["numFmtId"]=try owner.number(code)
            }
            try applyColors(record)
            let new=try owner.put(record,in:group)
            mapped[group,default:[:]][index]=new
            if group=="cellStyleXfs" {
                for entry in named[index] ?? [] { try owner.styleName(entry.copy(),index:new) }
            }
            return new
        }

        func update(_ element:PartXML) throws {
            let key:String
            switch element.name {
            case "row","c": key="s"
            case "col": key="style"
            case "phoneticPr": key="fontId"
            default: key=""
            }
            if !key.isEmpty,element[key] != nil || element.name=="c" {
                guard let old=Int(element[key] ?? "0") else { throw invalid }
                let new=try take(key=="fontId" ? "fonts":"cellXfs",index:old)
                if new != 0 || element[key] != nil { element[key]=String(new) }
            }
            for attr in element.attrs.keys where attr.lowercased().hasSuffix("dxfid") {
                guard let old=element[attr].flatMap(Int.init) else { throw invalid }
                element[attr]=String(try take("dxfs",index:old))
            }
            if element.name=="tableStyleInfo",let name=element["name"]?.lowercased(),let style=customs[name] {
                let copy=style.copy()
                for part in copy.elements("tableStyleElement") { try update(part) }
                let data=try copy.data()
                if let previous=owner.customStyles[name],previous != data {
                    throw DeskError("同名的数据表样式不同。请先在副本里调整样式名称。")
                }
                owner.customStyles[name]=data
                _=try owner.put(copy,in:"tableStyles")
            }
        }
    }

    func finish() -> PartXML {
        for group in Self.order {
            guard let list=pools[group] else { continue }
            list["count"]=String(list.children.count)
            root.children.append(list)
        }
        if let palette { root.children.append(palette) }
        return root
    }
}
