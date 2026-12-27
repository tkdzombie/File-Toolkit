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
    static func write(_ entries: [Int:String], from source: URL, to target: URL) throws {
        let scratch = try Scratch()
        defer { scratch.clean() }
        let plan = scratch.url("chapters")
        let lines = entries.keys.sorted().map { "\($0) \(entries[$0]!)\n" }.joined()
        try lines.write(to:plan,atomically:true,encoding:.utf8)
        try LocalPDF.run(["outline",source.path,plan.path,target.path],helper:.composer)
        let read = try PDFEngine.load(target)
        let reread = Dictionary(uniqueKeysWithValues: read.enumerated().compactMap { i,page in page.chapter.map { (i,$0) } })
        guard reread == entries else { throw DeskError("书签未能正确保存。") }
    }
}

extension Sheet {
    func exportTitle(visibleOnly:Bool) -> String? {
        visibleOnly && !chapterEdited ? nil : chapter
    }
}

extension ExportJob {
    func chapterEntries(_ batch:[Sheet]) throws -> [Int:String] {
        guard !batch.contains(where:\.covered) else { throw DeskError("请先导出遮盖后的副本，再为副本添加书签。") }
        var entries = [Int:String]()
        var used = Set<URL>()
        for (i,page) in batch.enumerated() {
            if tool == .organize && options.bookmarkSources && !options.clipToPixels {
                if used.insert(page.fileGroup).inserted { entries[i] = Chapters.title(original(page).deletingPathExtension().lastPathComponent) }
            } else if let chapter = page.exportTitle(visibleOnly:options.clipToPixels) {
                let value = Chapters.title(chapter)
                if !value.isEmpty { entries[i] = value }
            }
        }
        if tool == .outline && entries.isEmpty && !batch.contains(where:\.chapterEdited) { throw DeskError("请添加书签，或选中含书签的页面。") }
        return entries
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
                let titles = file.indices.filter { file[$0].chapter != nil }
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
        pages[i].chapter = title.isEmpty ? nil : title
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
