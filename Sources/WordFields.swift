import Foundation

/// A single Word field instruction may be split across formatted runs.
/// Inspect a complete instruction, leave its cached result as-is and
/// redirect intra-document references to the renamed bookmark.
enum WordFields {
    private final class Frame {
        var code=[PartXML]()
        var result=false
    }
    private static let incomplete=DeskError("拆分位置跨过一个域，或原文中的域不完整。")
    private static let external=DeskError("文档有引用外部数据的域，请先在原稿中确认并固定其内容。")

    static func rewrite(_ tree:PartXML,names:[String:String]) throws {
        var lookup=[String:String]()
        for (key,value) in names {
            let label=key.lowercased()
            guard lookup[label]==nil else { throw DeskError("文档有大小写不同的重名书签。") }
            lookup[label]=value
        }
        var stack=[Frame]()
        func finish(_ frame:Frame) throws {
            if frame.code.isEmpty { return }
            let raw=frame.code.map(\.text).joined()
            let adjusted=try remap(raw,names:lookup)
            if raw != adjusted,let first=frame.code.first {
                first.text=adjusted
                first["xml:space"]="preserve"
                for item in frame.code.dropFirst() { item.text="" }
            }
        }
        try tree.visit { node in
            switch node.name {
            case "w:hyperlink":
                if let name=node["w:anchor"],let mapped=lookup[name.lowercased()] { node["w:anchor"]=mapped }
            case "w:fldSimple":
                if let code=node["w:instr"] { node["w:instr"]=try remap(code,names:lookup) }
            case "w:fldChar":
                switch node["w:fldCharType"] {
                case "begin":
                    guard stack.count<64 else { throw incomplete }
                    stack.append(Frame())
                case "separate":
                    guard let frame=stack.last,!frame.result else { throw incomplete }
                    frame.result=true
                case "end":
                    guard let frame=stack.popLast() else { throw incomplete }
                    try finish(frame)
                default: throw incomplete
                }
            case "w:instrText":
                guard let frame=stack.last,!frame.result else { throw incomplete }
                frame.code.append(node)
            default: break
            }
        }
        guard stack.isEmpty else { throw incomplete }
    }

    private static func remap(_ raw:String,names:[String:String]) throws -> String {
        guard raw.utf8.count<=65_535 else { throw incomplete }
        var index=raw.startIndex
        func argument() -> Substring? {
            while index<raw.endIndex,raw[index].isWhitespace { index=raw.index(after:index) }
            guard index<raw.endIndex else { return nil }
            if raw[index]=="\"" {
                index=raw.index(after:index)
                let start=index
                while index<raw.endIndex,raw[index] != "\"" { index=raw.index(after:index) }
                let value=raw[start..<index]
                if index<raw.endIndex { index=raw.index(after:index) }
                return value
            }
            let start=index
            while index<raw.endIndex,!raw[index].isWhitespace { index=raw.index(after:index) }
            return raw[start..<index]
        }
        guard let keyword=argument()?.uppercased() else { return raw }
        var target:Substring?
        switch keyword {
        case "INCLUDETEXT","INCLUDEPICTURE","DDEAUTO","DDE","LINK","DATABASE","RD","INCLUDE","IMPORT":
            throw external
        case "REF","NOTEREF","PAGEREF","FOOTREF": target=argument()
        case "HYPERLINK","TOC","INDEX":
            let flag=keyword=="HYPERLINK" ? "\\l" : "\\b"
            var first=true
            while let token=argument() {
                if token.lowercased()==flag { target=argument(); break }
                if first,keyword=="HYPERLINK",!token.isEmpty,!token.hasPrefix("\\"),!token.hasPrefix("#") {
                    guard let scheme=URL(string:String(token))?.scheme?.lowercased(),
                          ["http","https","mailto"].contains(scheme) else { throw external }
                }
                first=false
            }
        default: break
        }
        guard let token=target,let new=names[token.lowercased()],token != new else { return raw }
        return raw.replacingCharacters(in:token.startIndex..<token.endIndex,with:new)
    }
}
