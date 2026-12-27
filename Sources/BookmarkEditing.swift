import Foundation

extension BookmarkTree {
    enum Action { case indent,outdent,up,down,remove,toggleOpen,retarget(Int) }

    func previous(_ i:Int) -> Int? {
        guard rows.indices.contains(i),i>0 else { return nil }
        var j=i-1
        while rows[j].depth>rows[i].depth {
            guard let parent=rows[j].mark.parent,let k=positions[parent],k<j else { return nil }
            j=k
        }
        return rows[j].depth==rows[i].depth ? j:nil
    }

    func next(_ i:Int) -> Int? {
        guard rows.indices.contains(i) else { return nil }
        let j=rows[i].end
        return rows.indices.contains(j) && rows[j].depth==rows[i].depth ? j:nil
    }
    func changing(_ id:UUID,_ action:Action) -> [Row]? {
        guard !invalid,let i=positions[id] else { return nil }
        var changed=rows
        let node=rows[i],end=node.end
        switch action {
        case .remove:
            for j in (i+1)..<end where rows[j].mark.parent==id { changed[j].mark.parent=node.mark.parent }
            changed.remove(at:i)
        case .toggleOpen:changed[i].mark.expanded.toggle()
        case let .retarget(index):
            changed[i].page=index
            changed[i].mark.destination = .init()
        case .indent:
            guard let j=previous(i),!rows[i..<end].contains(where:{ $0.depth>=Bookmark.maxDepth-1 }) else { return nil }
            changed[i].mark.parent=rows[j].id
            changed[j].mark.expanded=true
        case .outdent:
            guard let parent=node.mark.parent,let j=positions[parent] else { return nil }
            changed[i].mark.parent=rows[j].mark.parent
        case .up:
            guard let j=previous(i) else { return nil }
            changed.removeSubrange(i..<end)
            changed.insert(contentsOf:rows[i..<end],at:j)
        case .down:
            guard let j=next(i) else { return nil }
            changed.removeSubrange(j..<rows[j].end)
            changed.insert(contentsOf:rows[j..<rows[j].end],at:i)
        }
        // A folder that just lost its last child remains usable as a link.
        let parents=Set(changed.compactMap(\.mark.parent))
        for j in changed.indices where changed[j].mark.destination==nil && !parents.contains(changed[j].id) {
            changed[j].mark.destination = .init()
        }
        return changed
    }
}

extension Desk {
    private func applyBookmarks(_ rows:[BookmarkTree.Row]) {
        guard busy==nil,rows.count<=Bookmark.maxCount else { return }
        var next=pages
        for i in next.indices {
            let previous=next[i].bookmarks.count
            next[i].bookmarks.removeAll { !options.clipToPixels || $0.typed }
            if next[i].bookmarks.count != previous { next[i].chapterEdited=true }
        }
        for (pos,row) in rows.enumerated() {
            guard next.indices.contains(row.page) else { return }
            var mark=row.mark
            mark.order=pos+1
            mark.ordered=true
            next[row.page].bookmarks.append(mark)
            next[row.page].chapterEdited=true
        }
        guard !BookmarkTree(next).invalid else { error="请先减少书签层级。";return }
        checkpoint()
        pages=next
    }
    func adjustBookmark(_ id:UUID,_ action:BookmarkTree.Action) {
        let tree=BookmarkTree(pages,visibleOnly:options.clipToPixels)
        guard let rows=tree.changing(id,action) else { return }
        applyBookmarks(rows)
        if case let .retarget(i)=action,pages.indices.contains(i) { select(i) }
    }
    @discardableResult func addBookmark(_ raw:String,on page:Int,after id:UUID?=nil) -> UUID? {
        let title=Chapters.title(raw)
        guard !title.isEmpty,busy==nil,pages.indices.contains(page) else { return nil }
        let tree=BookmarkTree(pages,visibleOnly:options.clipToPixels)
        guard !tree.invalid,tree.rows.count<Bookmark.maxCount else { return nil }
        var rows=tree.rows
        let sibling=id.flatMap { tree.positions[$0] }.map { rows[$0] }
        let at=sibling?.end ?? rows.firstIndex(where:{ $0.depth==0 && $0.page>page }) ?? rows.count
        let mark=Bookmark(parent:sibling?.mark.parent,title:title,order:at,typed:true)
        rows.insert(.init(page:page,mark:mark),at:at)
        applyBookmarks(rows)
        return mark.id
    }
    func renameBookmark(_ id:UUID,_ raw:String,continuing:Bool) {
        let title=Chapters.title(raw)
        guard !title.isEmpty,busy==nil,pages.indices.contains(index),
              let slot=pages[index].bookmarks.firstIndex(where:{ $0.id==id && (!options.clipToPixels || $0.typed) }),
              pages[index].bookmarks[slot].title != title else { return }
        let page=index
        if !continuing { checkpoint() } else { result=nil }
        var changed=pages[page]
        changed.bookmarks[slot].title=title
        changed.bookmarks[slot].typed=true
        changed.chapterEdited=true
        pages[page]=changed
    }
    func sortBookmarks() {
        let tree=BookmarkTree(pages,visibleOnly:options.clipToPixels,byPage:true)
        guard !tree.invalid,!tree.rows.isEmpty else { return }
        applyBookmarks(tree.rows)
    }
}
