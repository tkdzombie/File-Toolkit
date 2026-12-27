import Foundation

/// Only read the content-type table and internal relationships. Do not
/// dereference external URLs. Standard document content stays opaque.
struct OfficeParts {
    static let extensions=["docx","xlsx","pptx"]
    let package:OPCArchive
    let images:[String]
    private let pictures:Set<String>
    let main:String
    init(_ file:URL,format:String?=nil) throws {
        let root:String,kind:String
        switch format ?? file.pathExtension.lowercased() {
        case "docx": root="word"; main="word/document.xml"; kind="wordprocessingml.document.main"
        case "xlsx": root="xl"; main="xl/workbook.xml"; kind="spreadsheetml.sheet.main"
        case "pptx": root="ppt"; main="ppt/presentation.xml"; kind="presentationml.presentation.main"
        default: throw DeskError("请选择 DOCX、XLSX 或 PPTX 原件。")
        }
        let zip=try OPCArchive(file)
        let parts=zip.names
        let types="[Content_Types].xml",links="_rels/.rels"
        guard let typeSize=zip.bytes(types),let linkSize=zip.bytes(links),typeSize>0,linkSize>0,
              typeSize<=8*1024*1024,linkSize<=2*1024*1024,(zip.bytes(main) ?? 0)>0 else {
            throw DeskError("缺少有效的 Office 文档目录。")
        }
        let manifest=try Manifest(zip.read(types),root:"Types")
        let relationships=try Manifest(zip.read(links),root:"Relationships")
        if manifest.protected || relationships.protected || parts.contains(where: { value in
            let key=(value.removingPercentEncoding ?? value).lowercased()
            return key.hasPrefix("_xmlsignatures/") || key.hasSuffix("/vbaproject.bin") ||
                key.hasSuffix("/vbaprojectsignature.bin")
        }) {
            throw DeskError("含有数字签名或宏，请先另存为未签名、无宏的 Office 副本。")
        }
        let type="application/vnd.openxmlformats-officedocument."+kind+"+xml"
        guard relationships.mains==[main],manifest.type(for:main)==type else {
            throw DeskError("文档内部格式与文件扩展名不符。")
        }
        package=zip
        let resources=parts.filter { path in
            guard path.hasPrefix(root+"/media/") else { return false }
            let fileType=(path as NSString).pathExtension.lowercased()
            let declared=manifest.type(for:path) ?? ""
            switch fileType {
            case "jpeg","jpg": return ["image/jpeg","image/jpg"].contains(declared)
            case "tif","tiff": return declared=="image/tiff"
            case "bmp": return ["image/bmp","image/x-ms-bmp"].contains(declared)
            case "png","gif","webp","heic","heif": return declared=="image/"+fileType
            default: return false
            }
        }
        pictures=Set(resources)
        images=resources.filter { ["jpg","jpeg","png"].contains(($0 as NSString).pathExtension.lowercased()) }
    }

    /// Traverse package relationships, not the ZIP directory. Ignore orphan
    /// images, docProps previews, hyperlinks, embedded packages and external
    /// targets. Header and worksheet drawings may be several parts away.
    func connectedImages() throws -> [String] {
        let root=main.split(separator:"/")[0]
        func resolve(_ target:String,base:[Substring]) -> String? {
            guard !target.isEmpty,target.utf8.count<=4096,!target.hasPrefix("//"),
                  target.rangeOfCharacter(from:CharacterSet(charactersIn:":\\?#"))==nil else { return nil }
            var path=target.hasPrefix("/") ? [] : base
            for segment in target.split(separator:"/") {
                if segment=="." { continue }
                if segment==".." {
                    guard !path.isEmpty else { return nil }
                    path.removeLast()
                } else { path.append(segment) }
            }
            guard path.first==root,path.count>1 else { return nil }
            return path.joined(separator:"/")
        }
        var work=[main],visited:Set<String>=[main],results=[String]()
        var index=0,bytes=0,relations=0
        while index<work.count {
            try Task.checkCancellation()
            let source=work[index]
            index+=1
            var base=source.split(separator:"/")
            let file=base.removeLast()
            let name=base.joined(separator:"/")+"/_rels/"+String(file)+".rels"
            guard let size=package.bytes(name) else { continue }
            bytes+=size
            let limit=DeskError("文档里的图片引用过多，请分成较小的文件。")
            guard size<=4*1024*1024,bytes<=64*1024*1024,work.count<=20_000 else { throw limit }
            let info=try Manifest(package.read(name),root:"Relationships",allowEmpty:true)
            relations+=info.targets.count
            guard relations<=200_000 else { throw limit }
            for entry in info.targets {
                guard let part=resolve(entry.path,base:base) else { continue }
                if entry.image {
                    if pictures.contains(part),visited.insert(part).inserted { results.append(part) }
                } else if (part.hasSuffix(".xml") || part.hasSuffix(".vml")),package.bytes(part) != nil,
                          visited.insert(part).inserted {
                    work.append(part)
                }
            }
        }
        return results
    }

    private final class Manifest:NSObject, XMLParserDelegate {
        var mains=[String]()
        var targets=[(image:Bool,path:String)]()
        var protected=false
        private var defaults=[String:String]()
        private var overrides=[String:String]()
        private let root:String
        private var level=0
        private var records=0
        private var rejected=false
        func type(for name:String) -> String? {
            overrides["/"+name] ?? defaults[(name as NSString).pathExtension.lowercased()]
        }
        init(_ data:Data,root:String,allowEmpty:Bool=false) throws {
            self.root=root
            super.init()
            guard let text=String(data:data,encoding:.utf8),!text.contains("\0"),
                  !text.contains("<!DOCTYPE"),!text.contains("<!ENTITY") else {
                throw DeskError("不支持此文档目录的 XML 编码或类型声明。")
            }
            let parser=XMLParser(data:data)
            parser.shouldProcessNamespaces=true
            parser.shouldResolveExternalEntities=false
            parser.externalEntityResolvingPolicy = .never
            parser.delegate=self
            guard parser.parse(),level==0,records>(allowEmpty ? 0 : 1),!rejected else { throw DeskError("Office 文档目录格式错误。") }
        }
        func parser(_ parser:XMLParser,didStartElement element:String,namespaceURI:String?,
                    qualifiedName:String?,attributes:[String:String]=[:]) {
            level+=1
            records+=1
            guard level<=2,records<=100_000,(level != 1 || element==root) else {
                rejected=true
                parser.abortParsing()
                return
            }
            guard level==2 else { return }
            if root=="Relationships",element=="Relationship",let rel=attributes["Type"] {
                if rel.lowercased().contains("digital-signature") { protected=true }
                guard let target=attributes["Target"],(attributes["TargetMode"] ?? "Internal")=="Internal" else { return }
                if rel.hasSuffix("/officeDocument") {
                    mains.append(target.hasPrefix("/") ? String(target.dropFirst()) : target)
                }
                if !rel.hasSuffix("/hyperlink") && !rel.hasSuffix("/oleObject") && !rel.hasSuffix("/package") {
                    targets.append((rel.hasSuffix("/image"),target))
                }
            } else if root=="Types",let type=attributes["ContentType"]?.lowercased() {
                if type.contains("macroenabled") || type.contains("vbaproject") || type.contains("digital-signature") {
                    protected=true
                }
                if element=="Override",let part=attributes["PartName"] {
                    if overrides.updateValue(type,forKey:part) != nil { rejected=true }
                } else if element=="Default",let ext=attributes["Extension"]?.lowercased() {
                    if defaults.updateValue(type,forKey:ext) != nil { rejected=true }
                }
            }
        }
        func parser(_ parser:XMLParser,didEndElement elementName:String,namespaceURI:String?,qualifiedName:String?) {
            level-=1
        }
    }
}
