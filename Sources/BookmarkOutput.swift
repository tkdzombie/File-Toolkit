import Foundation

extension Chapters {
    static func plan(_ rows:[BookmarkTree.Row]) throws -> String {
        let issue=DeskError("书签标题、层级或跳转位置无效，请检查后重试。")
        guard rows.count<=Bookmark.maxCount else { throw issue }
        var message="\(rows.count)\n",previous = -1,total=0
        for row in rows {
            try Task.checkCancellation()
            let m=row.mark
            let title=title(m.title)
            total+=title.utf8.count
            guard !title.isEmpty,(0...3).contains(m.flags),total<=32*1024*1024,
                  (0..<Bookmark.maxDepth).contains(row.depth),row.depth<=previous+1,
                  m.rgb.isEmpty || (m.rgb.count==3 && m.rgb.allSatisfy({ (0...1).contains($0) })) else { throw issue }
            previous=row.depth
            message+="\(row.page) \(row.depth) \(m.expanded ? 1:0) \(m.flags) \(m.rgb.count)"
            for x in m.rgb { message+=" \(x)" }
            if let dest=m.destination {
                guard dest.valid else { throw issue }
                message+=" "+dest.mode.rawValue
                for x in dest.values { message+=" "+(x.map { String($0) } ?? "~") }
            } else { message+=" -" }
            message+=" \(title.utf8.count)\n\(title)\n"
        }
        return message
    }

    static func write(_ entries:[Int:String],from source:URL,to target:URL) throws {
        let nodes=entries.keys.sorted().map { page in
            BookmarkTree.Row(page:page,mark:Bookmark(title:entries[page]!,order:page))
        }
        try write(nodes,from:source,to:target)
    }

    static func write(_ rows:[BookmarkTree.Row],from source:URL,to target:URL) throws {
        let scratch=try Scratch()
        defer { scratch.clean() }
        let file=scratch.url("bookmarks")
        try plan(rows).write(to:file,atomically:true,encoding:.utf8)
        try LocalPDF.run(["outline",source.path,file.path,target.path],helper:.composer)
        let read=try BookmarkTree(PDFEngine.load(target)).checked()
        guard read.count==rows.count,zip(rows,read).allSatisfy({ matches($0,$1) }) else {
            throw DeskError("书签未能完整保存，请检查标题或跳转位置。")
        }
    }

    private static func matches(_ a:BookmarkTree.Row,_ b:BookmarkTree.Row) -> Bool {
        let x=a.mark,y=b.mark
        guard a.page==b.page,a.depth==b.depth,title(x.title)==y.title,
              x.flags==y.flags,x.rgb.count==y.rgb.count,
              zip(x.rgb,y.rgb).allSatisfy({ abs($0-$1)<0.00001 }),
              x.destination?.mode==y.destination?.mode else { return false }
        if let src=x.destination,let dest=y.destination {
            for (u,v) in zip(src.values,dest.values) {
                if let u,let v {
                    if abs(u-v)>max(0.0001,abs(u)*0.000001) { return false }
                } else if u != v { return false }
            }
        }
        return true
    }
}
