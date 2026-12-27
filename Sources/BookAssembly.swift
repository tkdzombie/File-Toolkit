import Foundation

final class BookAssembly {
    private static let main="xl/workbook.xml"
    private static let mime="application/vnd.openxmlformats-officedocument.spreadsheetml."
    private let output=OPCOutput()
    private lazy var drawings=BookDrawings(output)
    private let styles=BookStyles()
    private let book=PartXML("workbook",["xmlns":BookParts.ns,"xmlns:r":OfficeWriter.rel])
    private let sheets=PartXML("sheets")
    private let defs=PartXML("definedNames")
    private let shared=PartXML("sst",["xmlns":BookParts.ns])
    private var links=[OfficeLink]()
    private var names=BookNames()
    private var stringCount=0,stringsSize=0
    private var seen=[Data:Int]()
    private var books=0,active:Int?
    private var date1904=false
    private var application:PartXML?

    /// Readers may use the producer/version pair to pick defaults for
    /// implicit titles, tick marks and table styles. Keep that compatibility
    /// hint without copying sheet titles, named ranges, company or author.
    private func compatibility(_ source:OfficeSource) throws {
        guard let name=try source.path("extended-properties",from:""),
              let size=source.package.bytes(name),size<=1_048_576 else { return }
        let props=try source.xml(name)
        let ns=OfficeWriter.base+"/officeDocument/2006/extended-properties"
        guard props.name=="Properties",props["xmlns"]==ns,
              props.first("Application")?.text.hasPrefix("Microsoft Excel")==true else { return }
        let app=PartXML("Application",text:"Microsoft Excel Compatible / File Toolkit")
        let info=PartXML("Properties",["xmlns":ns],[app])
        if let version=props.first("AppVersion")?.text,!version.isEmpty,version.utf8.count<=20,
           version.utf8.allSatisfy({ $0==46 || (48...57).contains($0) }) {
            info.children.append(PartXML("AppVersion",text:version))
        }
        application=info
    }

    private func connect(_ type:String,_ path:String) -> String {
        let id="rId\(links.count+1)"
        links.append(OfficeLink(id,type,OfficeLink.relative(path,to:Self.main)))
        return id
    }

    func append(_ source:BookParts,indices:[Int],freeze:Bool=false) throws {
        try Task.checkCancellation()
        let first=books==0
        books+=1
        guard books<=100,!indices.isEmpty,indices.allSatisfy({ source.tabs.indices.contains($0) }),
              Set(indices).count==indices.count,sheets.children.count+indices.count<=2000 else {
            throw DeskError("最多合并 2,000 张工作表。")
        }
        let assets=OfficeResources(source.input,output:output,ordinal:books)
        if first {
            date1904=source.uses1904
            try compatibility(source.input)
            if let template=try source.input.path("theme") {
                _=try connect("theme",assets.copy(template,role:"theme"))
            }
        } else if source.uses1904 != date1904 {
            throw DeskError("原稿使用不同的日期系统，请先统一为 1900 或 1904 日期系统，避免日期错位。")
        }
        try book.mergeNamespaces(source.root)
        if let strings=source.strings { try shared.mergeNamespaces(strings) }
        let refs=try BookReferences(source,indices:indices,offset:sheets.children.count,reserve:&names)
        let style=try BookStyles.Import(source,into:styles,first:first)
        var strings=[Int:Int]()
        for index in indices {
            try Task.checkCancellation()
            try autoreleasepool {
                let tab=source.tabs[index]
                let n=sheets.children.count+1
                let target="xl/worksheets/sheet\(n).xml"
                guard let title=refs.names[index] else { throw DeskError("工作表名称丢失。") }
                var attrs=["name":title,"sheetId":String(n),"r:id":connect("worksheet",target)]
                if !tab.visible { attrs["state"]=tab.state }
                else if active==nil { active=n-1 }
                sheets.children.append(PartXML("sheet",attrs))
                let xml=try source.input.xml(tab.path,expect:"worksheet")
                guard xml["xmlns"]==BookParts.ns,xml.first("sheetData") != nil else {
                    throw DeskError("无法读取工作表“\(tab.name)”。")
                }
                guard xml.first("sheetProtection")==nil,xml.first("protectedRanges")==nil else {
                    throw DeskError("工作表“\(tab.name)”有编辑保护。")
                }
                guard xml.first("oleObjects")==nil,xml.first("controls")==nil else {
                    throw DeskError("工作表“\(tab.name)”含特殊控件或嵌入对象。")
                }
                try formulas(xml,refs:refs,index:index,title:tab.name,freeze:freeze)
                try style.applyColors(xml)
                try xml.visit { node in
                    try style.update(node)
                    if node.name=="sheetView" {
                        node["tabSelected"]=nil
                        node["workbookViewId"]="0"
                    }
                    if node.name=="c" {
                        guard node["cm"]==nil,node["vm"]==nil else {
                            throw DeskError("工作表中含动态数组或特殊单元格元数据，无法保留。")
                        }
                        if node["t"]=="s" { try mapString(node,source:source,cache:&strings,styles:style) }
                    }
                    if node["xr:uid"] != nil { node["xr:uid"]=nil }
                }
                try drawings.write(xml,index:index,to:target,source:source,refs:refs,styles:style,assets:assets)
            }
        }
        defs.children+=try refs.definedNames()
    }

    private func mapString(_ cell:PartXML,source:BookParts,cache:inout [Int:Int],styles:BookStyles.Import) throws {
        guard let value=cell.first("v"),let key=Int(value.text),source.text.indices.contains(key) else {
            throw DeskError("工作表引用了缺失的文本。")
        }
        stringCount+=1
        if let mapped=cache[key] { value.text=String(mapped); return }
        let node=source.text[key].copy()
        try styles.applyColors(node)
        try node.visit { try styles.update($0) }
        let data=try node.data()
        let mapped=seen[data] ?? shared.children.count
        if mapped==shared.children.count {
            stringsSize+=data.count
            guard stringsSize<=48*1024*1024 else { throw DeskError("合并后的文字过多，请分批处理。") }
            seen[data]=mapped
            shared.children.append(node)
        }
        cache[key]=mapped
        value.text=String(mapped)
    }

    private func formulas(_ sheet:PartXML,refs:BookReferences,index:Int,title:String,freeze:Bool) throws {
        let cells=sheet.first("sheetData")?.elements("row").flatMap { $0.elements("c") } ?? []
        var frozen=Set<String>()
        for cell in cells {
            guard let formula=cell.first("f"),!formula.text.isEmpty else { continue }
            do { formula.text=try refs.formula(formula.text,sheet:index) }
            catch let error as OmittedTab {
                let label="“\(title)”\(cell["r"] ?? "")"
                guard freeze else {
                    throw DeskError("\(label) 引用了未选的“\(error.name)”。请一起导出，或选择「跨表公式转为值」。")
                }
                switch formula["t"] ?? "normal" {
                case "shared":
                    guard let key=formula["si"] else { throw DeskError("缺失共享公式编号。") }
                    frozen.insert(key)
                case "normal": try useValue(cell,title:title)
                default: throw DeskError("\(label) 是跨表数组公式。请将引用到的工作表一起导出。")
                }
            }
        }
        if !frozen.isEmpty {
            for cell in cells {
                if let formula=cell.first("f"),formula["t"]=="shared",let key=formula["si"],frozen.contains(key) {
                    try useValue(cell,title:title)
                }
            }
        }
        if let links=sheet.first("hyperlinks") {
            var kept=[PartXML]()
            for tag in links.children {
                if let location=tag["location"],tag["r:id"]==nil {
                    do { tag["location"]=try refs.formula(location,sheet:index) }
                    catch is OmittedTab { continue }
                }
                kept.append(tag)
            }
            links.children=kept
            if kept.isEmpty { sheet.remove(["hyperlinks"]) }
        }
        try sheet.visit { item in
            switch item.name {
            case "formula","formula1","formula2","xm:f","x14:f":
                item.text=try refs.formula(item.text,sheet:index)
            default: break
            }
        }
    }

    /// Use only an explicitly requested, stored result. A missing <v> or
    /// an empty numeric <v/> cannot be inferred or converted to a zero.
    private func useValue(_ cell:PartXML,title:String) throws {
        let invalid=DeskError("“\(title)”\(cell["r"] ?? "") 没有可靠的上次计算值。请在表格软件中重算并保存，或把相关工作表一起导出。")
        guard let value=cell.first("v") else { throw invalid }
        switch cell["t"] ?? "n" {
        case "n": guard Double(value.text)?.isFinite==true else { throw invalid }
        case "b": guard ["0","1","true","false"].contains(value.text) else { throw invalid }
        case "s","d": guard !value.text.isEmpty else { throw invalid }
        case "str":
            let item=PartXML("t",text:value.text)
            if value.text.first?.isWhitespace==true || value.text.last?.isWhitespace==true { item["xml:space"]="preserve" }
            cell["t"]="inlineStr"
            cell.remove(["v"])
            cell.insert(PartXML("is",[:],[item]),before:["extLst"])
        default: throw invalid
        }
        cell.remove(["f"])
    }

    func save(to target:URL) throws {
        guard let active else { throw DeskError("每份工作簿需要一张可见工作表。") }
        let view=PartXML("workbookView",["activeTab":String(active),"firstSheet":String(active)])
        book.children=[PartXML("workbookPr",["date1904":date1904 ? "1":"0"]),PartXML("bookViews",[:],[view]),sheets]
        if !defs.children.isEmpty { book.children.append(defs) }
        book.children.append(PartXML("calcPr",["calcId":"0","fullCalcOnLoad":"1","forceFullCalc":"1"]))
        _=connect("styles","xl/styles.xml")
        try output.add("xl/styles.xml",type:Self.mime+"styles+xml",xml:styles.finish())
        if !shared.children.isEmpty {
            shared["count"]=String(stringCount)
            shared["uniqueCount"]=String(shared.children.count)
            _=connect("sharedStrings","xl/sharedStrings.xml")
            try output.add("xl/sharedStrings.xml",type:Self.mime+"sharedStrings+xml",xml:shared)
        }
        try book.checkRelationships(links)
        var rootLinks=[OfficeLink("rId1","officeDocument",Self.main)]
        if let application {
            let app="docProps/app.xml"
            rootLinks.append(OfficeLink("rId2","extended-properties",app))
            try output.add(app,type:"application/vnd.openxmlformats-officedocument.extended-properties+xml",xml:application)
        }
        try output.relate("",rootLinks)
        try output.add(Self.main,type:Self.mime+"sheet.main+xml",xml:book)
        try output.relate(Self.main,links)
        try output.write(to:target)
    }
}
