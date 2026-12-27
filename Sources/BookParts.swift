import Foundation

/// A workbook is a directory of sheets, shared strings and formats. The
/// visible list is used for user-facing ranges. Hidden tabs stay hidden
/// when combining entire books and are never exported on their own.
final class BookParts {
    static let ns=OfficeWriter.base+"/spreadsheetml/2006/main"
    struct Tab {
        let name:String
        let path:String
        let state:String
        var visible:Bool { state=="visible" }
    }
    struct Table {
        let path:String
        let sheet:Int
        let name:String
        let xml:PartXML
    }
    let input:OfficeSource
    let root:PartXML
    let tabs:[Tab]
    let visible:[Int]
    let styles:PartXML?
    let strings:PartXML?
    let text:[PartXML]
    let tables:[Table]
    let uses1904:Bool

    init(_ url:URL) throws {
        try Task.checkCancellation()
        let source=try OfficeSource(url)
        let data=try source.xml(source.main,expect:"workbook")
        let invalid=DeskError("请使用包含可见工作表的标准 XLSX 文件。")
        guard data["xmlns"]==Self.ns,let sheets=data.first("sheets"),!sheets.children.isEmpty,
              sheets.children.count<=2000 else { throw invalid }
        if let lock=data.first("workbookProtection"),!lock.attrs.isEmpty {
            throw DeskError("工作簿设置了保护。请先在副本上检查编辑权限。")
        }
        if let restriction=data.first("fileSharing"),
           restriction["reservationPassword"] != nil || restriction["hashValue"] != nil {
            throw DeskError("工作簿设有修改密码，不能直接拆合。")
        }
        if let special=data.first("calcPr"),special["refMode"]=="R1C1" {
            throw DeskError("暂不支持 R1C1 形式的公式，请在副本里改用 A1 引用。")
        }
        let rels=try source.links(source.main)
        let unsupported:Set<String>=["externalLink","connections","pivotCacheDefinition","customXml","person","richValueRel"]
        guard data.first("externalReferences")==nil,data.first("pivotCaches")==nil,
              rels.allSatisfy({ !unsupported.contains($0.role) }) else {
            throw DeskError("工作簿包含外部数据源、数据透视表或协作批注，无法完整保留。")
        }
        let references=Dictionary(uniqueKeysWithValues:rels.map { ($0.id,$0) })
        let names=CharacterSet(charactersIn:"[]:*?/\\").union(.controlCharacters)
        var tabs=[Tab](),keys=Set<String>(),paths=Set<String>(),tables=[Table](),bytes=0
        for item in sheets.children {
            try Task.checkCancellation()
            guard item.name=="sheet",let title=item["name"],!title.isEmpty,
                  title.utf16.count<=31,keys.insert(title.lowercased()).inserted,title.rangeOfCharacter(from:names)==nil,
                  let id=item["r:id"],let link=references[id],link.role=="worksheet" else { throw invalid }
            let path=try link.path(in:source.main)
            let status=item["state"] ?? "visible"
            guard paths.insert(path).inserted,path.hasPrefix("xl/"),source.package.bytes(path) != nil,
                  ["visible","hidden","veryHidden"].contains(status) else { throw invalid }
            let sheet=tabs.count
            tabs.append(Tab(name:title,path:path,state:status))
            for part in try source.links(path) where part.role=="table" {
                let key=try part.path(in:path)
                bytes+=source.package.bytes(key) ?? 0
                guard bytes<=24*1024*1024,tables.count<10_000 else { throw DeskError("工作簿里的数据表过多。") }
                let xml=try source.xml(key,expect:"table")
                guard let title=xml["displayName"],!title.isEmpty,xml["name"]==nil || xml["name"]==title,
                      (try source.links(key)).isEmpty else { throw DeskError("暂不支持链接到外部数据的表。") }
                tables.append(Table(path:key,sheet:sheet,name:title,xml:xml))
            }
        }
        let indices=tabs.indices.filter { tabs[$0].visible }
        guard !indices.isEmpty else { throw invalid }
        input=source
        root=data
        self.tabs=tabs
        visible=indices
        self.tables=tables
        styles=try source.path("styles").map { try source.xml($0,expect:"styleSheet") }
        strings=try source.path("sharedStrings").map { try source.xml($0,expect:"sst") }
        text=strings?.elements("si") ?? []
        uses1904=["1","true","on"].contains(data.first("workbookPr")?["date1904"] ?? "0")
    }

    func worksheet(_ index:Int) throws -> PartXML {
        let tab=tabs[index]
        let xml=try input.xml(tab.path,expect:"worksheet")
        guard xml["xmlns"]==BookParts.ns,xml.first("sheetData") != nil else {
            throw DeskError("无法读取工作表“\(tab.name)”。")
        }
        guard xml.first("sheetProtection")==nil,xml.first("protectedRanges")==nil else {
            throw DeskError("工作表“\(tab.name)”有编辑保护。")
        }
        guard xml.first("oleObjects")==nil,xml.first("controls")==nil else {
            throw DeskError("工作表“\(tab.name)”含特殊控件或嵌入对象。")
        }
        return xml
    }

    func groups(_ mode:OfficeAssembly.Division) throws -> [[Int]] {
        try mode.groups(visible.count,sheets:true).map { $0.map { visible[$0] } }
    }

    func label(_ group:[Int]) -> String {
        guard let a=group.first,let b=group.last else { return "" }
        if a==b { return tabs[a].name }
        let positions=Dictionary(uniqueKeysWithValues:visible.enumerated().map { ($1,$0) })
        let ids=group.compactMap { positions[$0] }
        if !zip(ids,ids.dropFirst()).allSatisfy({ $1==$0+1 }) {
            return "工作表 "+PageSelection.format(ids).replacingOccurrences(of:",",with:"+")
        }
        return tabs[a].name+" – "+tabs[b].name
    }
}
