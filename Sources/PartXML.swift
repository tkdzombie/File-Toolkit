import Foundation

/// A small tree for package parts that need editing. Preserve prefixes and
/// whitespace-bearing text runs; do not resolve DTDs, XInclude or links.
final class PartXML {
    static let byteLimit=32*1024*1024
    static let nodeLimit=380_000
    let name:String
    var attrs:[String:String]
    var children:[PartXML]
    var text:String

    init(_ name:String,_ attrs:[String:String]=[:],_ children:[PartXML]=[],text:String="") {
        self.name=name
        self.attrs=attrs
        self.children=children
        self.text=text
    }
    subscript(_ key:String) -> String? {
        get { attrs[key] }
        set { attrs[key]=newValue }
    }
    func first(_ name:String) -> PartXML? { children.first { $0.name==name } }
    func elements(_ name:String) -> [PartXML] { children.filter { $0.name==name } }
    func visit(_ body:(PartXML)throws->Void) rethrows {
        try body(self)
        for child in children { try child.visit(body) }
    }
    func descendants(_ name:String) -> [PartXML] {
        var list=[PartXML]()
        visit { if $0.name==name { list.append($0) } }
        return list
    }
    func copy() -> PartXML { PartXML(name,attrs,children.map { $0.copy() },text:text) }
    func remove(_ names:Set<String>) { children.removeAll { names.contains($0.name) } }
    func insert(_ node:PartXML,before later:Set<String>) {
        let position=children.firstIndex { later.contains($0.name) } ?? children.endIndex
        children.insert(node,at:position)
    }
    func ensure(_ name:String,first:Bool=false) -> PartXML {
        if let existing=self.first(name) { return existing }
        let result=PartXML(name)
        if first { children.insert(result,at:0) } else { children.append(result) }
        return result
    }
    static func parse(_ data:Data,expect:String?=nil) throws -> PartXML {
        guard !data.isEmpty,data.count<=byteLimit,let text=String(data:data,encoding:.utf8),
              !text.contains("\0"),!text.contains("<!DOCTYPE"),!text.contains("<!ENTITY") else {
            throw DeskError("Office 内部 XML 过大、格式异常或含不支持的类型声明。")
        }
        let reader=Reader()
        let parser=XMLParser(data:data)
        parser.shouldProcessNamespaces=false
        parser.shouldResolveExternalEntities=false
        parser.externalEntityResolvingPolicy = .never
        parser.delegate=reader
        let ok=parser.parse()
        try Task.checkCancellation()
        guard ok,!reader.rejected,let root=reader.root,reader.stack.isEmpty,expect==nil || expect==root.name else {
            throw DeskError("Office 内部 XML 结构不支持或内容不完整。")
        }
        return root
    }

    private final class Reader:NSObject,XMLParserDelegate {
        var root:PartXML?
        var stack=[PartXML]()
        var rejected=false
        private var count=0
        private func reject(_ parser:XMLParser) { rejected=true; parser.abortParsing() }
        func parser(_ parser:XMLParser,didStartElement name:String,namespaceURI:String?,
                    qualifiedName:String?,attributes:[String:String]=[:]) {
            count+=1
            guard count<=PartXML.nodeLimit,stack.count<128,attributes.count<=1024,!Task.isCancelled else { reject(parser); return }
            let node=PartXML(name,attributes)
            if let parent=stack.last { parent.children.append(node) }
            else if root==nil { root=node }
            else { reject(parser); return }
            stack.append(node)
        }
        func parser(_ parser:XMLParser,foundCharacters string:String) { stack.last?.text.append(string) }
        func parser(_ parser:XMLParser,foundCDATA data:Data) {
            guard let text=String(data:data,encoding:.utf8) else { reject(parser); return }
            stack.last?.text.append(text)
        }
        func parser(_ parser:XMLParser,didEndElement name:String,namespaceURI:String?,qualifiedName:String?) {
            guard let node=stack.popLast(),node.name==name else { reject(parser); return }
            // Office block elements contain other elements; actual text
            // lives in leaves such as w:t, w:instrText, t, v, f and a:t.
            if !node.children.isEmpty && !node.text.isEmpty {
                guard node.text.utf8.allSatisfy({ $0==32 || $0==9 || $0==10 || $0==13 }) else { reject(parser); return }
                node.text=""
            }
        }
    }

    private static func escaped(_ raw:String,attribute:Bool) -> String {
        var out=raw
        if raw.contains("&") { out=out.replacingOccurrences(of:"&",with:"&amp;") }
        if raw.contains("<") { out=out.replacingOccurrences(of:"<",with:"&lt;") }
        if raw.contains(">") { out=out.replacingOccurrences(of:">",with:"&gt;") }
        if raw.utf8.contains(13) { out=out.replacingOccurrences(of:"\r",with:"&#13;") }
        if attribute {
            if raw.contains("\"") { out=out.replacingOccurrences(of:"\"",with:"&quot;") }
            if raw.utf8.contains(10) { out=out.replacingOccurrences(of:"\n",with:"&#10;") }
            if raw.utf8.contains(9) { out=out.replacingOccurrences(of:"\t",with:"&#9;") }
        }
        return out
    }
    private func append(to result:inout String,count:inout Int,depth:Int) throws {
        count+=1
        if count & 1023 == 0 { try Task.checkCancellation() }
        guard count<=Self.nodeLimit,depth<=128,attrs.count<=1024,result.utf8.count<Self.byteLimit else {
            throw DeskError("合并后的文档部件过大或嵌套过深，请分批处理。")
        }
        result+="<"+name
        for key in attrs.keys.sorted() {
            result+=" "+key+"=\""+Self.escaped(attrs[key]!,attribute:true)+"\""
        }
        if children.isEmpty && text.isEmpty { result+="/>"; return }
        result+=">"
        if !text.isEmpty { result+=Self.escaped(text,attribute:false) }
        for element in children { try element.append(to:&result,count:&count,depth:depth+1) }
        result+="</"+name+">"
    }
    func data() throws -> Data {
        try Task.checkCancellation()
        var result=#"<?xml version="1.0" encoding="UTF-8" standalone="yes"?>"#
        var count=0
        try append(to:&result,count:&count,depth:1)
        guard result.utf8.count<=Self.byteLimit else { throw DeskError("合并后的文档部件过大，请分批处理。") }
        try Task.checkCancellation()
        return Data(result.utf8)
    }
}
