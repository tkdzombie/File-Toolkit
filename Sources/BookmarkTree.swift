import Foundation

/// A flat, ordered view for navigation and serialization. A contiguous range
/// represents each subtree. An omitted parent never adopts unrelated children.
struct BookmarkTree {
    struct Row:Identifiable,Equatable {
        var page:Int
        var mark:Bookmark
        var depth=0
        var end=0
        var id:UUID { mark.id }
        func children(of position:Int) -> Range<Int> { (position+1)..<end }
    }
    private(set) var rows=[Row]()
    private(set) var positions=[UUID:Int]()
    private(set) var invalid=false
    var depth:Int { (rows.map(\.depth).max() ?? -1)+1 }
    var firstTitles:[Int:String] {
        Dictionary(rows.map { ($0.page,$0.mark.title) },uniquingKeysWith:{ current,_ in current })
    }

    init(_ pages:[Sheet],visibleOnly:Bool=false,byPage:Bool=false) {
        var flat=[Row](),groups=[URL:Int](),ranks=[Int](),seen=Set<UUID>()
        for (i,page) in pages.enumerated() where !page.bookmarks.isEmpty {
            let ordinal=groups[page.fileGroup] ?? groups.count
            groups[page.fileGroup]=ordinal
            for mark in page.bookmarks where !visibleOnly || mark.typed {
                guard flat.count<Bookmark.maxCount,seen.insert(mark.id).inserted else { invalid=true;continue }
                flat.append(Row(page:i,mark:mark))
                ranks.append(mark.ordered ? -1:ordinal)
            }
        }
        var map=[UUID:[Int]](),roots=[Int]()
        for i in flat.indices {
            if let parent=flat[i].mark.parent,seen.contains(parent) { map[parent,default:[]].append(i) }
            else { flat[i].mark.parent=nil;roots.append(i) }
        }
        func less(_ a:Int,_ b:Int)->Bool {
            if byPage,flat[a].page != flat[b].page { return flat[a].page<flat[b].page }
            if ranks[a] != ranks[b] { return ranks[a]<ranks[b] }
            if flat[a].mark.order != flat[b].mark.order { return flat[a].mark.order<flat[b].mark.order }
            return a<b
        }
        var traversed=0
        func visit(_ index:Int,_ depth:Int) {
            guard depth<Bookmark.maxDepth else { invalid=true;return }
            traversed+=1
            var row=flat[index]
            row.depth=depth
            let slot=rows.count
            rows.append(row)
            for child in (map[row.id] ?? []).sorted(by:less) { visit(child,depth+1) }
            if row.mark.destination==nil {
                // Empty folders can result from restricting the page range.
                if slot+1==rows.count { rows.removeLast();return }
                rows[slot].page=rows[slot+1].page
            }
            rows[slot].end=rows.count
            positions[row.id]=slot
        }
        for root in roots.sorted(by:less) { visit(root,0) }
        if traversed != flat.count { invalid=true }
    }

    func checked() throws -> [Row] {
        guard !invalid else { throw DeskError("书签过多、层级过深或有重复关系，请缩小范围。") }
        return rows
    }
}

extension Sheet {
    func exportTitle(visibleOnly:Bool) -> String? {
        bookmarks.first { !visibleOnly || $0.typed }?.title
    }
}
