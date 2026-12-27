import Foundation

/// Workbook identifiers are case insensitive. Sheet names have a 31 UTF-16
/// unit limit, while table and defined names cannot contain spaces.
struct BookNames {
    private var sheets=Set<String>(),identifiers=Set<String>()
    private var next=[String:Int]()
    mutating func reserve(_ source:String,sheet:Bool) throws -> String {
        let limit=sheet ? 31 : 255
        guard !source.isEmpty,source.utf16.count<=limit else { throw DeskError("工作表或名称过长。") }
        let key=source.lowercased()
        if sheet ? sheets.insert(key).inserted : identifiers.insert(key).inserted { return source }
        let tag=(sheet ? "s." : "n.")+key
        var index=next[tag] ?? 2
        while index<=100_000 {
            let suffix=sheet ? " (\(index))" : "_\(index)"
            var prefix=source
            while prefix.utf16.count+suffix.utf16.count>limit,!prefix.isEmpty { prefix.removeLast() }
            let result=prefix+suffix
            index+=1
            if sheet ? sheets.insert(result.lowercased()).inserted : identifiers.insert(result.lowercased()).inserted {
                next[tag]=index
                return result
            }
        }
        throw DeskError("重名的表过多，请分批处理。")
    }
}

struct OmittedTab:LocalizedError {
    let name:String
    var errorDescription:String? { "引用的工作表或数据表“\(name)”不在这份文件中。请将相关工作表一起导出。" }
}

/// Tokenize references only. Never evaluate formulas, expand names into
/// formulas, or replace substrings inside literal strings or structured
/// column selectors. Track global names transitively for sheet extraction.
final class BookReferences {
    private struct Key:Hashable {
        let scope:Int?
        let id:String
    }
    private final class Definition {
        let scope:Int?
        let xml:PartXML
        var visiting=false
        var ready=false
        init(_ scope:Int?,_ xml:PartXML) { self.scope=scope; self.xml=xml }
    }
    private var definitions=[Key:Definition]()
    private var ordered=[Definition]()
    private var selected=[String:String]()
    private var all=[String:Int]()
    private var tables=[String:String]()
    private var missingTables=Set<String>()
    private var restricted=false
    private let complete:Bool
    private(set) var names=[Int:String]()
    private(set) var tableNames=[String:String]()

    init(_ book:BookParts,indices:[Int],offset:Int,reserve:inout BookNames) throws {
        let included=Set(indices)
        complete=included.count==book.tabs.count
        restricted = !complete
        var positions=[Int:Int]()
        for (i,tab) in book.tabs.enumerated() { all[tab.name.lowercased()]=i }
        for (i,id) in indices.enumerated() {
            let label=book.tabs[id].name
            let name=try reserve.reserve(label,sheet:true)
            positions[id]=offset+i
            names[id]=name
            selected[label.lowercased()]=name
            if label != name { restricted=true }
        }
        var tableKeys=Set<String>()
        for table in book.tables {
            let key=table.name.lowercased()
            guard tableKeys.insert(key).inserted else { throw DeskError("数据表的名称重复。") }
            if included.contains(table.sheet) {
                let name=try reserve.reserve(table.name,sheet:false)
                tables[key]=name
                tableNames[table.path]=name
                if name != table.name { restricted=true }
            } else { missingTables.insert(key) }
        }
        let invalid=DeskError("工作簿中的名称或工作表引用无效。")
        for item in book.root.first("definedNames")?.elements("definedName") ?? [] {
            guard let raw=item["name"],!raw.isEmpty else { throw invalid }
            let id=raw.lowercased()
            guard !["auto_open","auto_close","_xlnm.auto_open","_xlnm.auto_close"].contains(id),
                  !["1","true"].contains(item["xlm"] ?? "0") else {
                throw DeskError("工作簿含有自动执行名称或宏，请使用无宏副本。")
            }
            let copy=item.copy()
            var scope:Int?
            if let owner=item["localSheetId"] {
                guard let n=Int(owner),book.tabs.indices.contains(n) else { throw invalid }
                guard let local=positions[n] else { continue }
                scope=n
                copy["localSheetId"]=String(local)
            } else {
                let name=try reserve.reserve(raw,sheet:false)
                copy["name"]=name
                if name != raw { restricted=true }
            }
            let key=Key(scope:scope,id:id)
            guard definitions[key]==nil,definitions.count<40_000 else { throw invalid }
            let definition=Definition(scope,copy)
            definitions[key]=definition
            ordered.append(definition)
        }
    }

    func definedNames() throws -> [PartXML] {
        for item in ordered {
            let builtIn=item.scope != nil && (item.xml["name"] ?? "").lowercased().hasPrefix("_xlnm.")
            if complete || builtIn { try materialize(item,depth:0) }
        }
        return ordered.filter(\.ready).map(\.xml)
    }

    private func materialize(_ item:Definition,depth:Int) throws {
        if item.ready { return }
        guard !item.visiting,depth<48 else { throw DeskError("存在循环或嵌套过深的工作簿名称引用。") }
        item.visiting=true
        defer { item.visiting=false }
        let value=try formula(item.xml.text,sheet:item.scope,depth:depth+1)
        item.xml.text=value
        item.ready=true
    }

    private func sheet(_ name:String,quoted:Bool) throws -> (String,Int) {
        let key=name.lowercased()
        guard let source=all[key] else {
            if name.contains(":") { throw DeskError("尚不能拆合含有跨多表区间引用的工作簿。") }
            throw DeskError("公式引用的工作表“\(name)”不在这份工作簿内。")
        }
        guard let label=selected[key] else { throw OmittedTab(name:name) }
        if !quoted,label==name { return (label,source) }
        return ("'"+label.replacingOccurrences(of:"'",with:"''")+"'",source)
    }

    func formula(_ raw:String,sheet scope:Int?,depth:Int=0) throws -> String {
        guard raw.utf8.count<=131_072 else { throw DeskError("工作簿公式过长。") }
        if raw.isEmpty { return raw }
        let malformed=DeskError("公式引号、工作表名称或结构化引用不完整，无法拆合。")
        var out="",i=raw.startIndex,qualified:Int?
        func advance() { i=raw.index(after:i) }
        func word(_ ch:Character) -> Bool {
            if ch.isASCII { return ch.isLetter || ch.isNumber || ch=="_" || ch=="." || ch=="\\" || ch=="$" }
            return !ch.isWhitespace
        }
        func quoted(_ q:Character) throws -> Substring {
            let from=i
            advance()
            while i<raw.endIndex {
                let token=raw[i]
                advance()
                if token==q {
                    if i<raw.endIndex,raw[i]==q { advance(); continue }
                    return raw[from..<i]
                }
            }
            throw malformed
        }
        while i<raw.endIndex {
            let ch=raw[i],start=i
            if ch=="\"" {
                out+=try quoted("\"")
                qualified=nil
            } else if ch=="'" {
                let token=try quoted("'")
                guard i<raw.endIndex,raw[i]=="!" else { throw malformed }
                let label=token.dropFirst().dropLast().replacingOccurrences(of:"''",with:"'")
                let (new,source)=try sheet(label,quoted:true)
                out+=new+"!"
                qualified=source
                advance()
            } else if ch=="[" {
                var level=0
                repeat {
                    let mark=raw[i]
                    advance()
                    if mark=="'",i<raw.endIndex { advance() }
                    else if mark=="[" { level+=1 }
                    else if mark=="]" { level-=1 }
                } while level>0 && i<raw.endIndex
                guard level==0 else { throw malformed }
                if i<raw.endIndex,word(raw[i]) || raw[i]=="!" { throw DeskError("公式引用了外部工作簿。") }
                out+=raw[start..<i]
                qualified=nil
            } else if word(ch) {
                while i<raw.endIndex,word(raw[i]) { advance() }
                let token=String(raw[start..<i])
                let id=token.lowercased()
                if i<raw.endIndex,raw[i]=="!" {
                    if start>raw.startIndex,raw[raw.index(before:start)]==":",qualified==nil {
                        throw DeskError("请检查公式的多表范围引用。")
                    }
                    if start>raw.startIndex,raw[raw.index(before:start)]=="#" { throw malformed }
                    let (new,source)=try sheet(token,quoted:false)
                    qualified=source
                    out+=new+"!"
                    advance()
                    continue
                }
                let local=qualified ?? scope
                qualified=nil
                if i<raw.endIndex,raw[i]=="(" {
                    let function=id.components(separatedBy:".").last ?? id
                    if restricted,["indirect","evaluate"].contains(function) {
                        throw DeskError("动态引用可能指向改名或未选的工作表，无法可靠调整。")
                    }
                    if ["webservice","rtd","call","register","exec","dde"].contains(function) {
                        throw DeskError("工作簿的公式含外部数据或程序调用。")
                    }
                    out+=token
                } else if let name=tables[id] { out+=name }
                else if missingTables.contains(id) { throw OmittedTab(name:token) }
                else if let def=definitions[Key(scope:local,id:id)] ?? definitions[Key(scope:nil,id:id)] {
                    try materialize(def,depth:depth)
                    out+=def.xml["name"] ?? token
                } else { out+=token }
            } else {
                if ch=="!" || ch=="|" { throw malformed }
                if !ch.isWhitespace { qualified=nil }
                out.append(ch)
                advance()
            }
        }
        return out
    }
}
