import PDFKit

/// Read PDF dictionaries directly. PDFOutline.destination can resolve to the
/// nearest page and loses FitR, null coordinates and non-target folder nodes.
/// No action is run. Only destinations inside this document are considered.
final class BookmarkReader {
    private typealias Dict=CGPDFDictionaryRef
    private typealias Obj=CGPDFObjectRef
    private let document:CGPDFDocument
    private var destinations=[Data:Obj]()
    private var pageNumbers=[Dict:Int]()
    private var visited=Set<Dict>()
    private var placed=[(Int,Bookmark)]()
    private var lost=0,totalText=0
    private var readNames=false
    private init(_ source:CGPDFDocument) { document=source }

    static func read(_ document:PDFDocument,into pages:inout [Sheet]) throws {
        guard !pages.isEmpty,let source=document.documentRef,let catalog=source.catalog,
              let list=dict(catalog,"Outlines"),let start=dict(list,"First") else { return }
        let reader=BookmarkReader(source)
        for index in pages.indices {
            if index & 255==0 { try Task.checkCancellation() }
            if let page=source.page(at:index+1)?.dictionary { reader.pageNumbers[page]=index }
        }
        _=try reader.walk(start,parent:nil,depth:0)
        for (number,link) in reader.placed.reversed() { pages[number].bookmarks.append(link) }
        // Children are processed before their parent. Restore source order
        // within each page, including folders sharing a child's first page.
        for i in pages.indices where pages[i].bookmarks.count>1 {
            pages[i].bookmarks.sort { $0.order<$1.order }
        }
        if reader.lost>0 { pages[0].hiddenBookmarks=reader.lost }
    }

    private static func dict(_ d:Dict,_ key:String)->Dict? {
        var value:Dict?
        return CGPDFDictionaryGetDictionary(d,key,&value) ? value:nil
    }
    private static func name(_ d:Dict,_ key:String)->String? {
        var value:UnsafePointer<CChar>?
        guard CGPDFDictionaryGetName(d,key,&value),let value else { return nil }
        return String(validatingCString:value)
    }
    private static func array(_ d:Dict,_ key:String)->CGPDFArrayRef? {
        var result:CGPDFArrayRef?
        return CGPDFDictionaryGetArray(d,key,&result) ? result:nil
    }
    private static func object(_ d:Dict,_ key:String)->Obj? {
        var obj:Obj?
        return CGPDFDictionaryGetObject(d,key,&obj) ? obj:nil
    }
    private static func integer(_ d:Dict,_ key:String)->Int {
        var number:CGPDFInteger=0
        return CGPDFDictionaryGetInteger(d,key,&number) ? number:0
    }

    private func walk(_ first:Dict,parent:UUID?,depth:Int) throws -> Int? {
        guard depth<Bookmark.maxDepth else { lost+=1;return nil }
        var page:Int?
        var next:Dict?=first
        while let current=next {
            try Task.checkCancellation()
            guard visited.count<Bookmark.maxCount,visited.insert(current).inserted else { lost+=1;break }
            let rank=visited.count
            next=Self.dict(current,"Next")
            var value:CGPDFStringRef?
            var title=""
            if CGPDFDictionaryGetString(current,"Title",&value),let value,CGPDFStringGetLength(value)<=8192,
               let string=CGPDFStringCopyTextString(value) {
                let raw=string as String
                title=Chapters.title(raw)
                if title.utf8.count<raw.utf8.count && raw.count>180 { lost+=1 }
            }
            totalText+=title.utf8.count
            guard totalText<=32*1024*1024 else { lost+=1;break }
            let target=try destination(current)
            let id=UUID()
            var child:Int?
            if let first=Self.dict(current,"First") {
                child=try walk(first,parent:title.isEmpty ? parent:id,depth:depth+1)
            }
            guard !title.isEmpty,let number=target?.0 ?? child else {
                if page==nil { page=child }
                lost+=1
                continue
            }
            var mark=Bookmark(id:id,parent:parent,title:title,order:rank)
            mark.destination=target?.1
            mark.expanded=Self.integer(current,"Count")>=0
            mark.flags=Self.integer(current,"F") & 3
            if let array=Self.array(current,"C"),CGPDFArrayGetCount(array)==3 {
                let rgb=(0..<3).compactMap { i -> Double? in
                    var x:CGPDFReal=0
                    guard CGPDFArrayGetNumber(array,i,&x),(0...1).contains(x) else { return nil }
                    return Double(x)
                }
                if rgb.count==3 { mark.rgb=rgb }
            }
            if target==nil && (Self.object(current,"A") != nil || Self.object(current,"Dest") != nil) { lost+=1 }
            placed.append((number,mark))
            if page==nil { page=number }
        }
        return page
    }

    private func destination(_ d:Dict) throws -> (Int,Bookmark.Destination)? {
        var obj=Self.object(d,"Dest")
        if obj==nil,let action=Self.dict(d,"A"),Self.name(action,"S")=="GoTo" {
            obj=Self.object(action,"D")
        }
        guard let obj,let a=try resolve(obj),CGPDFArrayGetCount(a)>=2 else { return nil }
        var p:Dict?,parameter:UnsafePointer<CChar>?
        guard CGPDFArrayGetDictionary(a,0,&p),let p,let number=pageNumbers[p] else { return nil }
        guard CGPDFArrayGetName(a,1,&parameter),let parameter,let raw=String(validatingCString:parameter),
              let mode=Bookmark.Destination.Mode(rawValue:raw) else { lost+=1;return (number,.init()) }
        var target=Bookmark.Destination(mode:mode)
        for i in 0..<mode.arity {
            var n:CGPDFReal=0,part:Obj?
            if CGPDFArrayGetNumber(a,2+i,&n) { target.values.append(Double(n)) }
            else if CGPDFArrayGetObject(a,2+i,&part),let part,CGPDFObjectGetType(part) == .null { target.values.append(nil) }
            else { lost+=1;return (number,.init()) }
        }
        guard target.valid else { lost+=1;return (number,.init()) }
        return (number,target)
    }

    private func resolve(_ obj:Obj,limit:Int=4) throws -> CGPDFArrayRef? {
        guard limit>0,let catalog=document.catalog else { return nil }
        var next:Obj?
        switch CGPDFObjectGetType(obj) {
        case .array:
            var result:CGPDFArrayRef?
            return CGPDFObjectGetValue(obj,.array,&result) ? result:nil
        case .dictionary:
            var dict:Dict?
            if CGPDFObjectGetValue(obj,.dictionary,&dict),let dict { next=Self.object(dict,"D") }
        case .name:
            var name:UnsafePointer<CChar>?
            if CGPDFObjectGetValue(obj,.name,&name),let name,let old=Self.dict(catalog,"Dests") {
                _=CGPDFDictionaryGetObject(old,name,&next)
            }
        case .string:
            var s:CGPDFStringRef?
            if CGPDFObjectGetValue(obj,.string,&s),let s,let key=Self.key(s) {
                if !readNames { try readDestinations(catalog) }
                next=destinations[key]
            }
        default:break
        }
        guard let next else { return nil }
        return try resolve(next,limit:limit-1)
    }

    private static func key(_ s:CGPDFStringRef) -> Data? {
        let count=CGPDFStringGetLength(s)
        guard count>0,count<=4096,let p=CGPDFStringGetBytePtr(s) else { return nil }
        return Data(bytes:p,count:count)
    }
    private func readDestinations(_ catalog:Dict) throws {
        readNames=true
        guard let names=Self.dict(catalog,"Names"),let root=Self.dict(names,"Dests") else { return }
        var pending=[root],seen=Set<Dict>(),budget=300_000,bytes=0
        while let current=pending.popLast(),budget>0 {
            try Task.checkCancellation()
            guard seen.insert(current).inserted else { continue }
            if let kids=Self.array(current,"Kids") {
                for i in 0..<min(budget,CGPDFArrayGetCount(kids)) {
                    budget-=1
                    var node:Dict?
                    if CGPDFArrayGetDictionary(kids,i,&node),let node { pending.append(node) }
                }
            }
            if let values=Self.array(current,"Names") {
                for i in 0..<min(budget,CGPDFArrayGetCount(values)/2) {
                    if i & 255==0 { try Task.checkCancellation() }
                    budget-=1
                    var s:CGPDFStringRef?,target:Obj?
                    if CGPDFArrayGetString(values,2*i,&s),let s,let key=Self.key(s),
                       CGPDFArrayGetObject(values,2*i+1,&target),let target {
                        bytes+=key.count
                        guard bytes<=32*1024*1024 else { return }
                        destinations[key]=target
                    }
                }
            }
        }
    }
}
