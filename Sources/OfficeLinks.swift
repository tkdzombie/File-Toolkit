import Foundation

/// Addresses always refer to ZIP entries. Internal absolute paths start at
/// the package root. They are never interpreted as a path on the computer.
struct OfficeLink {
    static let ns=OfficeWriter.base+"/package/2006/relationships"
    let id:String
    let type:String
    let target:String
    let external:Bool

    init(_ id:String,_ role:String,_ target:String,external:Bool=false) {
        self.id=id
        self.type=role.contains("/") ? role : OfficeWriter.rel+"/"+role
        self.target=target
        self.external=external
    }
    var role:String { String(type.split(separator:"/").last ?? "") }
    var xml:PartXML {
        var attrs=["Id":id,"Type":type,"Target":target]
        if external { attrs["TargetMode"]="External" }
        return PartXML("Relationship",attrs)
    }
    static func relationships(_ source:String) -> String {
        guard !source.isEmpty else { return "_rels/.rels" }
        var parts=source.split(separator:"/")
        let file=String(parts.removeLast())+".rels"
        return (parts.map(String.init)+["_rels",file]).joined(separator:"/")
    }
    static func resolve(_ target:String,from source:String) -> String? {
        guard !target.isEmpty,target.utf8.count<=4096,!target.hasPrefix("//"),
              target.rangeOfCharacter(from:CharacterSet(charactersIn:":\\?#"))==nil else { return nil }
        var path=target.hasPrefix("/") ? [] : Array(source.split(separator:"/").dropLast())
        for segment in target.split(separator:"/") {
            if segment=="." { continue }
            if segment==".." {
                guard !path.isEmpty else { return nil }
                path.removeLast()
            } else { path.append(segment) }
        }
        return path.isEmpty ? nil : path.joined(separator:"/")
    }
    static func relative(_ name:String,to source:String) -> String {
        let from=Array(source.split(separator:"/").dropLast()),to=name.split(separator:"/")
        var i=0
        while i<from.count && i<to.count-1 && from[i]==to[i] { i+=1 }
        return String(repeating:"../",count:from.count-i)+to.dropFirst(i).joined(separator:"/")
    }
    func path(in source:String) throws -> String {
        guard !external,let path=Self.resolve(target,from:source) else { throw DeskError("文档包含外部文件或无效的部件引用。") }
        return path
    }
    func hyperlink(_ newID:String) throws -> OfficeLink {
        guard external,role=="hyperlink",let scheme=URL(string:target)?.scheme?.lowercased(),
              ["http","https","mailto"].contains(scheme) else {
            throw DeskError("存在需要从本机或外部加载的内容。请先将其嵌入原稿。")
        }
        return OfficeLink(newID,type,target,external:true)
    }
    static func parse(_ data:Data) throws -> [OfficeLink] {
        let doc=try PartXML.parse(data,expect:"Relationships")
        let failure=DeskError("无法解析文档部件关系。")
        guard doc["xmlns"]==ns,doc.children.count<=30_000 else { throw failure }
        var ids=Set<String>()
        return try doc.children.map { entry in
            guard entry.name=="Relationship",let id=entry["Id"],!id.isEmpty,ids.insert(id).inserted,
                  let type=entry["Type"],type.contains("/"),let target=entry["Target"],!target.isEmpty,
                  ["External","Internal"].contains(entry["TargetMode"] ?? "Internal") else { throw failure }
            return OfficeLink(id,type,target,external:entry["TargetMode"]=="External")
        }
    }
}

final class OfficeSource {
    let file:URL
    let parts:OfficeParts
    var package:OPCArchive { parts.package }
    var main:String { parts.main }
    private var defaults=[String:String]()
    private var overrides=[String:String]()
    private var relationships=[String:[OfficeLink]]()
    private var linkBytes=0

    init(_ file:URL) throws {
        self.file=file
        parts=try OfficeParts(file)
        let types=try PartXML.parse(parts.package.read("[Content_Types].xml"),expect:"Types")
        for type in types.children {
            guard let mime=type["ContentType"] else { throw DeskError("文档缺少部件类型。") }
            if let path=type["PartName"] { overrides[path]=mime }
            else if let ext=type["Extension"] { defaults[ext.lowercased()]=mime }
        }
    }
    func type(_ name:String) throws -> String {
        let ext=(name as NSString).pathExtension.lowercased()
        guard let mime=overrides["/"+name] ?? defaults[ext] else { throw DeskError("文档有未知类型的部件。") }
        return mime
    }
    func links(_ name:String) throws -> [OfficeLink] {
        if let cached=relationships[name] { return cached }
        let path=OfficeLink.relationships(name)
        guard let size=package.bytes(path) else { return [] }
        linkBytes+=size
        guard size<=4*1024*1024,linkBytes<=32*1024*1024 else { throw DeskError("文档中的引用过多。") }
        let result=try OfficeLink.parse(package.read(path))
        relationships[name]=result
        return result
    }
    func path(_ role:String,from source:String?=nil) throws -> String? {
        let name=source ?? main
        let items=try links(name).filter { $0.role==role }
        guard items.count<=1 else { throw DeskError("文档包含冲突的关系。") }
        return try items.first?.path(in:name)
    }
    func xml(_ name:String,expect:String?=nil) throws -> PartXML {
        guard let size=package.bytes(name),size<=PartXML.byteLimit else {
            throw DeskError("“\(file.lastPathComponent)”中缺少必要的内容或部件过大。")
        }
        return try PartXML.parse(package.read(name),expect:expect)
    }
}
