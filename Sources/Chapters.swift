import Foundation

enum SplitMode: String, CaseIterable, Codable {
    case size = "固定页数", bytes = "限制体积", ranges = "自定范围", equal = "平均分成", parity = "分奇偶页", bookmarks = "按书签"
}

enum Chapters {
    static func title(_ input: String) -> String {
        let text = input.split(whereSeparator: { $0.isWhitespace || $0.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) }).joined(separator:" ")
        var value = ""
        for c in text.prefix(180) {
            guard value.utf8.count + c.utf8.count <= 1024 else { break }
            value.append(c)
        }
        return value.trimmingCharacters(in:.whitespaces)
    }

    static func filename(_ title: String?) -> String {
        let bad = CharacterSet(charactersIn:"/\\:*?\"<>|").union(.controlCharacters)
        let name = (title ?? "").components(separatedBy:bad).joined(separator:" ").trimmingCharacters(in:.whitespaces.union(.init(charactersIn:".")))
        return name.isEmpty ? "" : "-" + Self.title(name)
    }
}

extension ExportJob {
    func outlineRows(_ batch:[Sheet]) throws -> [BookmarkTree.Row] {
        guard !batch.contains(where:\.covered) else { throw DeskError("请先导出遮盖后的副本，再为副本添加书签。") }
        let tree=BookmarkTree(batch,visibleOnly:options.clipToPixels)
        let entries=try tree.checked()
        if tool == .organize && options.bookmarkSources && !options.clipToPixels &&
            options.grouping == .together && bySource.count>1 {
            var order=[URL](),first=[URL:Int]()
            for (i,page) in batch.enumerated() where first[page.fileGroup]==nil {
                order.append(page.fileGroup)
                first[page.fileGroup]=i
            }
            let parts=Dictionary(grouping:entries,by:{ batch[$0.page].fileGroup })
            var result=[BookmarkTree.Row]()
            for source in order {
                guard let i=first[source] else { continue }
                let title=Chapters.title(original(batch[i]).deletingPathExtension().lastPathComponent)
                let parent=Bookmark(title:title.isEmpty ? "文档 \(result.count+1)":title,order:i+1)
                let start=result.count
                result.append(.init(page:i,mark:parent))
                for var child in parts[source] ?? [] {
                    guard child.depth+1<Bookmark.maxDepth else { throw DeskError("书签过深，请取消用文件名创建书签。") }
                    child.depth+=1
                    if child.depth==1 { child.mark.parent=parent.id }
                    result.append(child)
                }
                result[start].end=result.count
            }
            return result
        }
        if tool == .outline && entries.isEmpty && !batch.contains(where:\.chapterEdited) {
            throw DeskError("请添加书签，或选中含书签的页面。")
        }
        return entries
    }
    func chapterEntries(_ batch:[Sheet]) throws -> [Int:String] {
        Dictionary(try outlineRows(batch).map { ($0.page,$0.mark.title) },uniquingKeysWith:{ first,_ in first })
    }

    func splitGroups() throws -> [[Sheet]] {
        var results = [[Sheet]]()
        var total = 0
        for file in bySource {
            try Task.checkCancellation()
            guard let head = file.first else { continue }
            let filename = original(head).lastPathComponent
            let n = file.count
            switch options.splitMode {
            case .bytes:
                // Final boundaries require rendering. Each source is one
                // independent input group until the export actually runs.
                guard (1...1_000_000).contains(options.splitLimitKB) else { throw DeskError("请输入 1 到 1000000 KB。") }
                results.append(file)
            case .size:
                guard options.splitSize > 0 else { throw DeskError("每份至少 1 页。") }
                let size = min(n,options.splitSize)
                for i in stride(from:0,to:n,by:size) { results.append(Array(file[i..<min(i+size,n)])) }
            case .equal:
                let k = options.partsCount
                guard k > 0, k <= n else { throw DeskError("\(filename) 最多可分 \(n) 份。") }
                var start = 0
                for i in 0..<k {
                    let end = start + n/k + (i < n%k ? 1 : 0)
                    results.append(Array(file[start..<end]))
                    start = end
                }
            case .parity:
                for i in 0..<min(n,2) { results.append(stride(from:i,to:n,by:2).map { file[$0] }) }
            case .ranges:
                guard options.parts.utf8.count <= 16_384 else { throw DeskError("页码过长，请分批导出。") }
                let fields = options.parts.split(omittingEmptySubsequences:false,whereSeparator:{ ",，、".contains($0) })
                for field in fields {
                    let places = field.trimmingCharacters(in:.whitespacesAndNewlines)
                        .replacingOccurrences(of:"+",with:",").replacingOccurrences(of:"＋",with:",")
                    guard !places.isEmpty, let indices = try? PageSelection.parse(places,count:n) else {
                        throw DeskError("\(filename) 共 \(n) 页，请检查第 \(results.count % fields.count + 1) 组页码。")
                    }
                    total += indices.count
                    guard total <= max(pages.count,100_000) else { throw DeskError("重复导出页数过多，请分批拆分。") }
                    results.append(indices.map { file[$0] })
                }
            case .bookmarks:
                guard !file.contains(where:\.covered) else { throw DeskError("请先导出遮盖后的副本，再为副本分章。") }
                let rows=try BookmarkTree(file).checked()
                let titles=Set(rows.filter { $0.depth<options.bookmarkDepth }.map(\.page)).sorted()
                guard !titles.isEmpty else { throw DeskError("\(filename) 没有可用的一级书签。") }
                let starts = titles[0] == 0 ? titles : [0] + titles
                for (a,b) in zip(starts,starts.dropFirst() + [n]) { results.append(Array(file[a..<b])) }
            }
        }
        return results
    }
}

extension Desk {
    func setChapter(_ raw: String, on id: UUID, continuing:Bool = false) {
        guard busy == nil, let i = pages.firstIndex(where: { $0.id == id }) else { return }
        let title = Chapters.title(raw)
        guard title != (pages[i].exportTitle(visibleOnly:options.clipToPixels) ?? "") else { return }
        if !continuing { checkpoint() }
        else { result = nil }
        if let j=pages[i].bookmarks.firstIndex(where:{ !options.clipToPixels || $0.typed }) {
            if title.isEmpty { pages[i].bookmarks.remove(at:j) }
            else {
                pages[i].bookmarks[j].title=title
                pages[i].bookmarks[j].typed=true
            }
        } else if !title.isEmpty {
            pages[i].bookmarks.append(Bookmark(title:title,order:i+1,typed:true))
        }
        pages[i].chapterEdited = true
    }
    func useFileTitles() {
        guard busy == nil else { return }
        var used = Set<URL>()
        var next = pages
        for (i,page) in pages.enumerated() where used.insert(page.fileGroup).inserted {
            next[i].chapter = Chapters.title(original(page).deletingPathExtension().lastPathComponent)
            next[i].chapterEdited = true
        }
        checkpoint()
        pages = next
    }
}
