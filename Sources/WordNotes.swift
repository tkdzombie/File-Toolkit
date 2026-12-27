import Foundation

/// Each of these stories is a single package part for the whole document.
/// Select only references anchored in retained text. Separator ids are
/// configurable and can overlap normal ids in an unrelated document.
final class WordNotes {
    static let extended="http://schemas.microsoft.com/office/2011/relationships/commentsExtended"
    private static let w14="http://schemas.microsoft.com/office/word/2010/wordml"
    private static let w15="http://schemas.microsoft.com/office/word/2012/wordml"
    private static let kinds=["footnote","endnote","comment"]
    private static let separators=["separator":"-1","continuationSeparator":"0","continuationNotice":"-2"]
    private var next=[String:Int]()
    private var lineKinds=[String:Set<String>]()
    private var merged=[String:PartXML]()
    private let replies=PartXML("w15:commentsEx",["xmlns:w15":w15])
    private var serial=0

    struct Fragment {
        let name:String
        let originalPath:String
        let tree:PartXML
        var path:String { "word/"+name+".xml" }
    }

    func select(_ doc:WordParts,body:PartXML) throws -> [Fragment] {
        var result=[Fragment]()
        for kind in Self.kinds {
            let tag="w:"+kind,role=kind+"s"
            var refs=[PartXML](),begin=[PartXML](),end=[PartXML]()
            for root in [body]+result.map(\.tree) {
                root.visit { item in
                    if item.name==tag+"Reference" { refs.append(item) }
                    if kind=="comment" {
                        if item.name=="w:commentRangeStart" { begin.append(item) }
                        if item.name=="w:commentRangeEnd" { end.append(item) }
                    }
                }
            }
            if refs.isEmpty && begin.isEmpty && end.isEmpty { continue }
            let invalid=DeskError("文档中的注释编号重复或缺失。请检查脚注、尾注和批注。")
            func ids(_ elements:[PartXML]) throws -> Set<String> {
                let keys=Set(elements.compactMap { $0["w:id"] })
                guard keys.count==elements.count else { throw invalid }
                return keys
            }
            let selected=try ids(refs)
            let starts=try ids(begin)
            guard try starts==ids(end),starts.isSubset(of:selected) else {
                throw DeskError("拆分位置跨过一条批注。请调整拆分方式，或在副本里处理这条批注。")
            }
            guard let (path,source)=try doc.annotation(role,expect:tag+"s") else { throw invalid }
            let tree=PartXML(tag+"s",source.attrs)
            var names=[String:String]()
            let all=source.elements(tag)
            guard try selected.isSubset(of:ids(all)) else { throw invalid }
            let threads=kind=="comment" ? try linkedComments(doc,all:all,selected:selected) : [:]
            for original in all {
                guard let id=original["w:id"] else { throw invalid }
                let copy:PartXML
                let type=original["w:type"] ?? "normal"
                if kind != "comment",type != "normal" {
                    guard let new=Self.separators[type],!selected.contains(id) else { throw invalid }
                    if !lineKinds[kind,default:[]].insert(type).inserted { continue }
                    copy=original.copy()
                    copy["w:id"]=new
                } else {
                    guard selected.contains(id) || threads[id] != nil else { continue }
                    next[kind,default:0]+=1
                    let new=String(next[kind,default:0])
                    names[id]=new
                    copy=original.copy()
                    copy["w:id"]=new
                    if kind=="comment" {
                        copy.visit { $0["w14:paraId"]=nil }
                    }
                    if let paraID=threads[id] {
                        tree["xmlns:w14"]=Self.w14
                        tree["xmlns:mc"]="http://schemas.openxmlformats.org/markup-compatibility/2006"
                        tree["mc:Ignorable"]=(tree["mc:Ignorable"] ?? "")+" w14"
                        copy.descendants("w:p").last?["w14:paraId"]=paraID
                    }
                }
                try WordParts.validate(copy,allowNotes:false,allowComments:kind != "comment")
                tree.children.append(copy)
            }
            for anchor in refs+begin+end {
                guard let id=anchor["w:id"],let new=names[id] else { throw invalid }
                anchor["w:id"]=new
            }
            let combined=merged[role] ?? PartXML(tag+"s",WordParts.namespaces)
            try combined.mergeNamespaces(tree)
            combined.children+=tree.children
            merged[role]=combined
            result.append(Fragment(name:role,originalPath:path,tree:tree))
        }
        return result
    }

    /// Replies do not have separate markers in the body. Their parent links
    /// refer to the last paragraph of a comment, not its numeric comment id.
    private func linkedComments(_ doc:WordParts,all:[PartXML],selected:Set<String>) throws -> [String:String] {
        guard let (_,info)=try doc.annotation("commentsExtended",expect:"w15:commentsEx") else { return [:] }
        let error=DeskError("批注的回复记录不完整，无法正确保留对话。")
        guard info["xmlns:w15"]==Self.w15 else { throw error }
        var source=[String:String](),rows=[String:PartXML](),offspring=[String:[String]](),todo=[String]()
        for item in all {
            guard let id=item["w:id"],let p=item.descendants("w:p").last?["w14:paraId"]?.uppercased() else { continue }
            guard source[p]==nil else { throw error }
            source[p]=id
            if selected.contains(id) { todo.append(p) }
        }
        for item in info.elements("w15:commentEx") {
            guard let id=item["w15:paraId"]?.uppercased(),rows[id]==nil else { throw error }
            rows[id]=item
            if let parent=item["w15:paraIdParent"]?.uppercased() { offspring[parent,default:[]].append(id) }
        }
        var order=[String](),replacement=[String:String](),paragraphs=[String:String]()
        while let key=todo.popLast() {
            if replacement[key] != nil { continue }
            guard let comment=source[key] else { throw error }
            serial+=1
            let new=String(format:"%08X",serial)
            replacement[key]=new
            paragraphs[comment]=new
            order.append(key)
            todo+=offspring[key] ?? []
        }
        for key in order {
            var attrs=["w15:paraId":replacement[key]!]
            if let row=rows[key] {
                attrs["w15:done"]=row["w15:done"]
                if let parent=row["w15:paraIdParent"]?.uppercased() {
                    guard let new=replacement[parent] else { throw error }
                    attrs["w15:paraIdParent"]=new
                }
            }
            replies.children.append(PartXML("w15:commentEx",attrs))
        }
        return paragraphs
    }

    func save(_ output:OPCOutput,settings:PartXML,reference:(String,String)->Void) throws {
        for kind in Self.kinds {
            let role=kind+"s",tag="w:"+kind,path="word/"+role+".xml"
            guard let root=merged[role] else { continue }
            if kind != "comment" {
                let special=root.children.filter { ($0["w:type"] ?? "normal") != "normal" }
                let normal=root.children.filter { ($0["w:type"] ?? "normal")=="normal" }
                root.children=special+normal
                let props=settings.first(tag+"Pr") ?? PartXML(tag+"Pr")
                props.remove([tag])
                for item in special {
                    if let id=item["w:id"] { props.children.append(PartXML(tag,["w:id":id])) }
                }
                if settings.first(tag+"Pr")==nil,!props.children.isEmpty {
                    var later:Set<String>=["w:compat","w:themeFontLang","w:decimalSymbol","w:listSeparator","w:clrSchemeMapping"]
                    if kind=="footnote" { later.insert("w:endnotePr") }
                    settings.insert(props,before:later)
                }
            }
            try output.add(path,type:"application/vnd.openxmlformats-officedocument.wordprocessingml."+role+"+xml",xml:root)
            reference(role,path)
        }
        if !replies.children.isEmpty {
            let path="word/commentsExtended.xml"
            try output.add(path,type:"application/vnd.ms-word.commentsExtended+xml",xml:replies)
            reference(Self.extended,path)
        }
    }
}
