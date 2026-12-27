import Foundation

/// Copy a selected chart and its editable workbook, SmartArt, images, audio
/// or video under independent, generated part names. Never open a hyperlink
/// or follow a path outside a package. Resources are shared within an input.
final class OfficeResources {
    static let media:Set<String>=["image","audio","video","media"]
    private static let xmlParts:[String:(String,String)]=[
        "chart":("charts","chart"),"chartEx":("charts","chartEx"),"chartUserShapes":("drawings","drawing"),
        "chartStyle":("charts","style"),"chartColorStyle":("charts","colors"),
        "diagramData":("diagrams","data"),"diagramLayout":("diagrams","layout"),
        "diagramDrawing":("diagrams","drawing"),"diagramQuickStyle":("diagrams","quickStyle"),
        "diagramColors":("diagrams","colors"),"theme":("theme","theme"),"themeOverride":("theme","themeOverride")
    ]
    private let input:OfficeSource
    private let output:OPCOutput
    private let base:String
    private let ordinal:Int
    private var copies=[String:(String,String)]()
    var chartFormula:((String)throws->String)?

    init(_ input:OfficeSource,output:OPCOutput,ordinal:Int) {
        self.input=input
        self.output=output
        self.ordinal=ordinal
        base=String(input.main.split(separator:"/")[0])+"/"
    }

    func redirect(_ link:OfficeLink,from:String,to:String,id:String?=nil) throws -> OfficeLink {
        let newID=id ?? link.id
        if link.role=="hyperlink" { return try link.hyperlink(newID) }
        let path=try link.path(in:from)
        let dest=try copy(path,role:link.role,level:0)
        return OfficeLink(newID,link.type,OfficeLink.relative(dest,to:to))
    }

    func copy(_ path:String,role:String,level:Int=0) throws -> String {
        try Task.checkCancellation()
        let error=DeskError("不支持文档中的链接、特殊媒体或嵌入对象。请先将其转换为普通图片。")
        if let (kind,result)=copies[path] {
            guard kind==role || (Self.media.contains(kind) && Self.media.contains(role)) else { throw error }
            return result
        }
        guard level<16,copies.count<20_000,path.hasPrefix(base) else { throw error }
        let type=try input.type(path),related=try input.links(path)
        let number="\(ordinal)_\(copies.count+1)"
        if Self.media.contains(role) {
            let ext=(path as NSString).pathExtension.lowercased()
            let kind=type.lowercased().split(separator:"/").first ?? ""
            guard !ext.isEmpty,ext.utf8.count<=10,related.isEmpty,["image","video","audio"].contains(kind),
                  role != "image" || kind=="image" else { throw error }
            let dest=base+"media/"+role+number+"."+ext
            copies[path]=(role,dest)
            let archive=input.package
            try output.add(dest,type:type) { try archive.read(path) }
            return dest
        }
        if role=="package" {
            guard level>0,related.isEmpty,path.hasSuffix(".xlsx"),
                  type=="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet" else { throw error }
            let dest=base+"embeddings/data"+number+".xlsx"
            copies[path]=(role,dest)
            let archive=input.package
            try output.add(dest,type:type) {
                let bytes=try archive.read(path)
                try Self.checkWorkbook(bytes)
                return bytes
            }
            return dest
        }
        guard let (folder,key)=Self.xmlParts[role],type.hasSuffix("+xml") else { throw error }
        let dest=base+folder+"/"+key+number+".xml"
        copies[path]=(role,dest)
        let xml=try input.xml(path)
        if role=="chart" { Self.normalizeAxes(xml) }
        if let chartFormula,role=="chart" || role=="chartEx" {
            try xml.visit { item in
                if item.name.split(separator:":").last=="f" { item.text=try chartFormula(item.text) }
            }
        }
        var links=[OfficeLink]()
        for rel in related {
            if rel.role=="hyperlink" { links.append(try rel.hyperlink(rel.id)); continue }
            if rel.role=="package" && !["chart","chartEx"].contains(role) { throw error }
            let target=try copy(rel.path(in:path),role:rel.role,level:level+1)
            links.append(OfficeLink(rel.id,rel.type,OfficeLink.relative(target,to:dest)))
        }
        try xml.checkRelationships(links)
        try output.add(dest,type:type,xml:xml)
        try output.relate(dest,links)
        return dest
    }

    /// Axis identifiers are unsigned in the schema. Some producers write
    /// negative values and some readers treat keys above Int32.max as
    /// identical. Allocate free low keys for both ends of a cross-reference.
    static func normalizeAxes(_ chart:PartXML) {
        var axes=[(PartXML,Int)](),used=Set<Int>()
        chart.visit { item in
            guard let key=item.name.split(separator:":").last,key=="axId" || key=="crossAx",
                  let id=item["val"].flatMap(Int.init) else { return }
            if id<0 { axes.append((item,id)) }
            else { used.insert(id) }
        }
        var next=1,map=[Int:String]()
        for (item,id) in axes {
            if map[id]==nil {
                while used.contains(next) { next+=1 }
                map[id]=String(next)
                next+=1
            }
            item["val"]=map[id]
        }
    }

    /// Chart workbooks are data, not an arbitrary embedded OLE application.
    /// Inspect the ZIP directory in a private temporary directory. No
    /// workbook or application is executed while checking the data.
    private static func checkWorkbook(_ bytes:Data) throws {
        let fm=FileManager.default
        let dir=fm.temporaryDirectory.appendingPathComponent("FileToolkit-"+UUID().uuidString,isDirectory:true)
        try fm.createDirectory(at:dir,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        defer { try? fm.removeItem(at:dir) }
        let file=dir.appendingPathComponent("chart.xlsx")
        try bytes.write(to:file,options:.withoutOverwriting)
        let book=try OfficeSource(file)
        _=try book.xml(book.main,expect:"workbook")
        for path in book.package.names {
            try Task.checkCancellation()
            let key=path.lowercased()
            if key.contains("/externallinks/") || key.contains("/embeddings/") ||
                key.contains("/activex/") || key.hasSuffix("/connections.xml") || key.hasSuffix(".bin") {
                throw DeskError("图表引用外部数据或特殊工作簿，无法完整合并。")
            }
            if key.hasSuffix(".rels") {
                for rel in try OfficeLink.parse(book.package.read(path)) where rel.external {
                    _=try rel.hyperlink(rel.id)
                }
            }
        }
    }
}

extension PartXML {
    func checkRelationships(_ links:[OfficeLink]) throws {
        let available=Set(links.map(\.id))
        try visit { item in
            for (name,value) in item.attrs where name.hasPrefix("r:") || name=="o:relid" {
                if !value.isEmpty,!available.contains(value) { throw DeskError("文档中的图片、媒体或跳转目标缺失。") }
            }
        }
    }
}
