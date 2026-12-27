import AppKit
import PDFKit

extension PageSelection {
    static func format(_ values: [Int]) -> String {
        var chunks = [String]()
        var start = 0
        while start < values.count {
            var end = start
            while end + 1 < values.count && values[end + 1] == values[end] + 1 { end += 1 }
            let a = values[start] + 1, b = values[end] + 1
            chunks.append(start == end ? "\(a)" : "\(a)-\(b)")
            start = end + 1
        }
        return chunks.joined(separator: ",")
    }
}

extension Desk {
    func clearRange() {
        if !options.range.isEmpty { options.range = "" }
        rangeAnchor = nil
    }
    func togglePage(_ position: Int) {
        guard busy == nil, pages.indices.contains(position) else { return }
        var chosen = explicitRange
        if !chosen.insert(position).inserted { chosen.remove(position) }
        options.range = PageSelection.format(chosen.sorted())
        rangeAnchor = chosen.isEmpty ? nil : pages[position].id
        select(chosen.contains(position) ? position : chosen.min() ?? position)
    }
    func selectAllPages() {
        guard busy == nil, let first = pages.first else { return }
        options.range = pages.count == 1 ? "1" : "1-\(pages.count)"
        rangeAnchor = selected ?? first.id
    }
    func moveBatch(_ id: UUID, to target: Int) {
        guard busy == nil, pages.indices.contains(target), let origin = pages.firstIndex(where:{ $0.id == id }) else { return }
        let chosen = explicitRange
        guard chosen.contains(origin), chosen.count > 1 else { move(id,to:target); return }
        guard !chosen.contains(target) else { return }
        let destination = pages[target].id
        let group = chosen.sorted().map { pages[$0] }
        var rest = pages.enumerated().compactMap { chosen.contains($0.offset) ? nil : $0.element }
        guard let i = rest.firstIndex(where:{ $0.id == destination }) else { return }
        rest.insert(contentsOf:group,at:i + (origin < target ? 1 : 0))
        checkpoint()
        pages = rest
        selected = id
        clearRange()
    }
    func duplicateSelection() {
        guard busy == nil, let id = selected else { return }
        let chosen = explicitRange.sorted()
        guard let last = chosen.last else { duplicate(id); return }
        let copies = chosen.map { pages[$0].duplicate() }
        checkpoint()
        pages.insert(contentsOf:copies,at:last+1)
        select(last+1)
        clearRange()
    }
    func rotateSelection(steps: Int = 1) {
        guard busy == nil, let id = selected else { return }
        let chosen = explicitRange
        guard !chosen.isEmpty else { rotate(id,steps:steps); return }
        checkpoint()
        var result = pages
        for i in chosen { for _ in 0..<steps { result[i].rotateClockwise() } }
        pages = result
    }
    /// A duplex scan is either a single stack (fronts, then backs), or
    /// two separate documents. Never guess a split across unequal batches.
    func interleave(reverseBack: Bool) {
        guard busy == nil, pages.count > 2, let first = pages.first else { return }
        var frontCount = (pages.count + 1) / 2
        if sourceCount > 1 && !pages.allSatisfy(\.isPicture) {
            frontCount = pages.prefix { $0.fileGroup == first.fileGroup }.count
            guard sourceCount == 2, frontCount == (pages.count + 1) / 2 else {
                error = "请先排好正面和背面。两叠页数应相同，正面也可以多一页。"
                return
            }
        }
        var ordered = [Sheet]()
        ordered.reserveCapacity(pages.count)
        for i in 0..<frontCount {
            ordered.append(pages[i])
            if i < pages.count - frontCount {
                ordered.append(pages[reverseBack ? pages.count - 1 - i : frontCount + i])
            }
        }
        checkpoint()
        pages = ordered
        clearRange()
        select(0)
    }
    var explicitRange: Set<Int> {
        if options.range.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return [] }
        return Set((try? PageSelection.parse(options.range, count: pages.count)) ?? [])
    }
    func clickPage(_ position: Int, modifiers: NSEvent.ModifierFlags) {
        guard pages.indices.contains(position) else { return }
        if modifiers.contains(.shift) || modifiers.contains(.command) {
            var set = explicitRange
            if rangeAnchor == nil { rangeAnchor = selected }
            if set.isEmpty { set.insert(index) }
            if modifiers.contains(.shift) {
                let anchor = pages.firstIndex(where: { $0.id == rangeAnchor }) ?? index
                let joined = Set(min(anchor, position)...max(anchor, position))
                set = modifiers.contains(.command) ? set.union(joined) : joined
            } else if !set.insert(position).inserted {
                set.remove(position)
            }
            options.range = PageSelection.format(set.sorted())
            select(set.contains(position) ? position : set.min() ?? position)
            if set.isEmpty { rangeAnchor = nil }
        } else {
            if rangeAnchor != nil || overview { clearRange() }
            select(position)
        }
    }
    func duplicate(_ id: UUID) {
        guard busy == nil, let i = pages.firstIndex(where: { $0.id == id }) else { return }
        checkpoint()
        let copy = pages[i].duplicate()
        pages.insert(copy, at: i+1)
        selected = copy.id
        options.range = ""
        rangeAnchor = nil
    }
    func reverseOrder() {
        guard busy == nil, pages.count > 1 else { return }
        checkpoint()
        pages.reverse()
        options.range = ""
        rangeAnchor = nil
    }
    func rotateRange() {
        guard busy == nil, let values = try? PageSelection.parse(options.range, count: pages.count), !values.isEmpty else { return }
        checkpoint()
        var adjusted = pages
        for i in values { adjusted[i].rotateClockwise() }
        pages = adjusted
    }
    func removeRange() {
        let values = explicitRange
        guard busy == nil, let first = values.min(), values.count < pages.count else { return }
        checkpoint()
        pages = pages.enumerated().compactMap { values.contains($0.offset) ? nil : $0.element }
        options.range = ""
        rangeAnchor = nil
        select(min(pages.count - 1, first))
        if let tool, !modes.contains(tool) { changeTool(.organize) }
    }
    func invertRange() {
        let included = explicitRange
        let values = pages.indices.filter { !included.contains($0) }
        guard !values.isEmpty else { toast("没有其他页面"); return }
        options.range = PageSelection.format(Array(values))
        rangeAnchor = nil
    }
}

enum PageFilter: String, CaseIterable {
    case landscape = "横向页", portrait = "纵向页", blank = "疑似空白页", duplicate = "疑似重复页"
}

extension Desk {
    func filterPages(_ mode: PageFilter) {
        guard busy == nil, !pages.isEmpty else { return }
        let files = pages
        busy = "筛选\(mode.rawValue)…"
        Task {
            defer { busy = nil }
            do {
                let chosen = try await background { try PDFEngine.select(mode, from: files) }
                guard let first = chosen.first else { toast("没有\(mode.rawValue)"); return }
                rangeAnchor = nil
                options.range = PageSelection.format(chosen)
                select(first)
                if mode == .blank || mode == .duplicate {
                    overview = true
                    toast("已选中 \(chosen.count) 页，移除前请检查")
                } else { toast("选中 \(chosen.count) 页") }
            } catch is CancellationError { toast("已停止") }
            catch { self.error = error.localizedDescription }
        }
    }
    func insertBlank(after id: UUID) {
        guard busy == nil, let i = pages.firstIndex(where: { $0.id == id }) else { return }
        do {
            let original = pages[i]
            let size = try PDFEngine.dimensions(original)
            let scale = min(1, 14_400 / max(size.width, size.height))
            var box = CGRect(x: 0, y: 0, width: max(1, size.width * scale), height: max(1, size.height * scale))
            try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let url = temp.appendingPathComponent(UUID().uuidString + ".pdf")
            guard let context = CGContext(url as CFURL, mediaBox: &box, nil) else { throw DeskError("无法创建空白页。") }
            context.beginPDFPage(nil)
            context.endPDFPage()
            context.closePDF()
            var page = Sheet(source: url)
            page.revision = try FileStamp(url)
            page.parentSource = original.fileGroup
            checkpoint()
            pages.insert(page, at: i + 1)
            options.range = ""
            rangeAnchor = nil
            select(i + 1)
        } catch { self.error = error.localizedDescription }
    }
}
