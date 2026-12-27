import Foundation

/// Presentation order comes from p:sldIdLst, not a lexical sort of the
/// package paths. A slide number can differ from its physical file name.
final class SlideParts {
    static let ns=OfficeWriter.base+"/presentationml/2006/main"
    let input:OfficeSource
    let root:PartXML
    let slides:[String]
    let size:PartXML
    let width:Int
    let height:Int
    let masters:Set<String>
    let slideIDs:[String]
    private var titles=[String:String]()

    init(_ file:URL) throws {
        try Task.checkCancellation()
        let source=try OfficeSource(file)
        let xml=try source.xml(source.main,expect:"p:presentation")
        let error=DeskError("请使用包含完整幻灯片和母版的标准 PPTX。")
        guard xml["xmlns:p"]==Self.ns,let ids=xml.first("p:sldIdLst"),
              !ids.children.isEmpty,ids.children.count<=10_000 else { throw error }
        guard xml.first("p:modifyVerifier")==nil else { throw DeskError("演示稿设置了编辑保护。") }
        guard (xml.first("p:embeddedFontLst")?.children.isEmpty ?? true) else {
            throw DeskError("暂时无法合并带嵌入字体的演示稿，请先在副本里移除嵌入字体。")
        }
        let refs=try source.links(source.main)
        let links=Dictionary(uniqueKeysWithValues:refs.map { ($0.id,$0) })
        func ordered(_ list:[PartXML],role:String) throws -> [String] {
            var seen=Set<String>(),keys=Set<String>()
            return try list.map { entry in
                guard let id=entry["r:id"],let key=entry["id"],keys.insert(key).inserted,
                      let relation=links[id],relation.role==role else { throw error }
                let path=try relation.path(in:source.main)
                guard path.hasPrefix("ppt/"),seen.insert(path).inserted,source.package.bytes(path) != nil else { throw error }
                return path
            }
        }
        let slideNames=try ordered(ids.elements("p:sldId"),role:"slide")
        let masterNames=try ordered(xml.first("p:sldMasterIdLst")?.elements("p:sldMasterId") ?? [],role:"slideMaster")
        guard slideNames.count==ids.children.count,!masterNames.isEmpty else { throw error }
        let size=xml.first("p:sldSz") ?? PartXML("p:sldSz",["cx":"9144000","cy":"6858000"])
        guard let x=size["cx"].flatMap(Int.init),let y=size["cy"].flatMap(Int.init),
              (1...100_000_000).contains(x),(1...100_000_000).contains(y) else { throw error }
        input=source
        root=xml
        self.size=size
        width=x
        height=y
        slides=slideNames
        masters=Set(masterNames)
        slideIDs=ids.elements("p:sldId").compactMap { $0["id"] }
    }

    func label(_ indices:[Int]) throws -> String {
        guard let first=indices.first,let last=indices.last,slides.indices.contains(first) else {
            throw DeskError("请选择已有幻灯片。")
        }
        if first != last {
            let range=PageSelection.format(indices).replacingOccurrences(of:",",with:"+").replacingOccurrences(of:"-",with:"–")
            return "第 \(range) 页"
        }
        let path=slides[first]
        if let label=titles[path] { return label }
        let page=try input.xml(path,expect:"p:sld")
        let title=page.first("p:cSld")?.first("p:spTree")?.elements("p:sp").first {
            let role=$0.first("p:nvSpPr")?.first("p:nvPr")?.first("p:ph")?["type"]
            return role=="title" || role=="ctrTitle"
        }
        let raw=title?.descendants("a:t").map(\.text).joined() ?? ""
        let name=raw.trimmingCharacters(in:.whitespacesAndNewlines)
        let result=name.isEmpty ? "第 \(first+1) 页" : String(name.prefix(100))
        titles[path]=result
        return result
    }
}
