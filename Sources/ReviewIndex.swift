import PDFKit

/// Index geometry and already-visible comments in document order. Only the
/// selected page needs the PDFium visibility pass for its quoted text.
struct ReviewIndex {
    final class Item:Identifiable {
        let row:Int
        let entry:Excerpt
        var id:Excerpt.Key { entry.id }
        init(_ row:Int,_ entry:Excerpt) { self.row=row; self.entry=entry }
    }
    private let rows:[ExcerptOptions.Filter:[Item]]
    private let positions:[ExcerptOptions.Filter:[Excerpt.Key:Int]]
    private let byPage:[Int:[Item]]

    init(_ pages:[Sheet]) throws {
        let snapshot=try InputSnapshot(pages)
        let documents=PDFEngine.Documents()
        var all=[Item](),bytes=0,regions=0
        for (row,page) in pages.enumerated() {
            try Task.checkCancellation()
            try autoreleasepool {
                for entry in try Excerpt.read(page,documents:documents,includeQuotes:false) {
                    bytes+=entry.comment.utf8.count+entry.author.utf8.count
                    regions+=entry.regions.count
                    guard all.count<100_000,bytes<=64*1024*1024,regions<=1_000_000 else {
                        throw DeskError("批注太多，请分段查看。")
                    }
                    all.append(Item(row,entry))
                }
            }
        }
        try snapshot.validate()
        byPage=Dictionary(grouping:all,by:\.row)
        var sets=[ExcerptOptions.Filter:[Item]]()
        var keys=[ExcerptOptions.Filter:[Excerpt.Key:Int]]()
        for filter in ExcerptOptions.Filter.allCases {
            let items=filter == .all ? all : all.filter { filter.includes($0.entry) }
            sets[filter]=items
            var map=[Excerpt.Key:Int]()
            for (i,item) in items.enumerated() {
                guard map.updateValue(i,forKey:item.id)==nil else { throw DeskError("重复的批注索引。") }
            }
            keys[filter]=map
        }
        rows=sets
        positions=keys
    }
    func matching(_ filter:ExcerptOptions.Filter,query:String="") -> [Item] {
        let needle=query.trimmingCharacters(in:.whitespacesAndNewlines)
        let set=rows[filter] ?? []
        if needle.isEmpty { return set }
        return set.filter { $0.entry.comment.localizedCaseInsensitiveContains(needle) }
    }
    func position(_ id:Excerpt.Key?,in filter:ExcerptOptions.Filter) -> Int? {
        guard let id else { return nil }
        return positions[filter]?[id]
    }
    func member(_ item:Item,in filter:ExcerptOptions.Filter) -> Bool {
        guard let i=position(item.id,in:filter) else { return false }
        return rows[filter]?[i] === item
    }
    func hit(_ point:CGPoint,row:Int,tolerance:CGSize,filter:ExcerptOptions.Filter) -> Item? {
        var best:Item?, score=CGFloat.infinity
        for item in byPage[row] ?? [] where filter.includes(item.entry) {
            for rect in item.entry.regions where rect.insetBy(dx:-tolerance.width,dy:-tolerance.height).contains(point) {
                let rank=rect.width*rect.height+(rect.contains(point) ? 0 : 2)
                if rank<=score { best=item; score=rank }
            }
        }
        return best
    }
}

extension Desk {
    func focusReview(_ item:ReviewIndex.Item) {
        guard tool == .highlights, !home,busy==nil,activeDraft==nil,
              reviewIndex?.member(item,in:options.excerpts.filter)==true,
              pages.indices.contains(item.row),pages[item.row].id==item.id.page else { return }
        if index != item.row { select(item.row) }
        excerptFocus=item.entry
    }
    func stepReview(_ direction:Int) {
        guard let reviewIndex,direction==1 || direction == -1 else { return }
        let filter=options.excerpts.filter
        let list=reviewIndex.matching(filter)
        guard let first=list.first,let last=list.last else { return }
        if let position=reviewIndex.position(excerptFocus?.id,in:filter) {
            focusReview(list[(position+list.count+direction)%list.count])
        } else if direction>0 {
            focusReview(list.first { $0.row>=index } ?? first)
        } else {
            focusReview(list.last { $0.row<=index } ?? last)
        }
    }
    func pickReview(at point:CGPoint,tolerance:CGSize) {
        guard let item=reviewIndex?.hit(point,row:index,tolerance:tolerance,filter:options.excerpts.filter) else { return }
        focusReview(item)
    }
}
