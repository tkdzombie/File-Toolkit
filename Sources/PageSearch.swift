import AppKit
import PDFKit

struct PageSearch {
    struct Hit: Identifiable {
        let id = UUID()
        let page: UUID
        let box: CGRect
        let turns: Int
        let ocr: Bool
    }
    var term = "" { didSet { if term != oldValue { clear() } } }
    var replacement = ""
    var exact = false { didSet { if exact != oldValue { clear() } } }
    var scan = false { didSet { if scan != oldValue { clear() } } }
    var hits = [Hit]()
    var searched = false
    var cursor = 0
    var current: Hit? { hits.indices.contains(cursor) ? hits[cursor] : nil }
    var needle: String { ChineseText.readable(term.trimmingCharacters(in:.whitespacesAndNewlines)) }
    var flags: NSString.CompareOptions { exact ? [.literal] : [.caseInsensitive, .widthInsensitive] }
    mutating func clear() { searched = false; cursor = 0; hits = [] }

    // Store only geometry and ephemeral page IDs. The query and matches never
    // go to UserDefaults, logs, or the exported PDF.
    func locate(in pages: [Sheet], nativeOnly:Bool = false, progress: (Int) -> Void) throws -> [Hit] {
        guard !needle.isEmpty else { return [] }
        let snapshot = try InputSnapshot(pages)
        var result = [Hit]()
        var document: PDFDocument?
        var url: URL?
        let limit = 20_000
        let exceeded = DeskError("匹配项过多，请缩小页码范围或输入更长的关键词。")
        for (i,sheet) in pages.enumerated() {
            try Task.checkCancellation()
            progress(i+1)
            try autoreleasepool {
                var needsOCR = true
                var native = [CGRect]()
                if !scan && !sheet.isPicture && sheet.notes.allSatisfy({ $0.kind.isMarkup }) {
                    if sheet.source != url { document = PDFDocument(url:sheet.source); url = sheet.source }
                    guard let doc = document, !doc.isLocked, doc.allowsCopying,
                          let page = doc.page(at:sheet.index) else { throw DeskError("无法查找文档的文字。") }
                    let old = page.rotation
                    defer { if page.rotation != old { page.rotation = old } }
                    if sheet.turns != 0 { page.rotation = (old+sheet.turns*90)%360 }
                    let transform = page.transform(for:.cropBox)
                    let frame = page.bounds(for:.cropBox).applying(transform)
                    guard !frame.isEmpty else { throw DeskError("页面尺寸无效。") }
                    let text = ChineseText.readable(page.string ?? "") as NSString
                    needsOCR = !nativeOnly && (text.length == 0 || (text.length < 500 && PDFImages.hasScan(page.pageRef)))
                    var start = 0
                    while start < text.length {
                        try Task.checkCancellation()
                        let range = text.range(of:needle, options:flags, range:NSRange(location:start,length:text.length-start))
                        guard range.location != NSNotFound && range.length > 0 else { break }
                        start = NSMaxRange(range)
                        guard let selection = page.selection(for:range) else { continue }
                        let local = selection.bounds(for:page).applying(transform)
                        let normalized = CGRect(x:(local.minX-frame.minX)/frame.width, y:(frame.maxY-local.maxY)/frame.height,
                                                width:local.width/frame.width, height:local.height/frame.height)
                        let box = normalized.intersection(sheet.crop)
                        guard !box.isEmpty, box.width * box.height >= normalized.width * normalized.height * 0.75 else { continue }
                        guard result.count < limit else { throw exceeded }
                        native.append(box)
                        result.append(Hit(page:sheet.id,box:box,turns:((page.rotation/90)%4+4)%4,ocr:false))
                    }
                }
                if needsOCR && !nativeOnly {
                    let crop = sheet.crop
                    for rect in try TextEngine.matchingLines(sheet,needle:needle,options:flags) {
                        let box = CGRect(x:crop.minX + rect.minX*crop.width, y:crop.minY + rect.minY*crop.height,
                                         width:rect.width*crop.width, height:rect.height*crop.height)
                        guard !box.isEmpty, !native.contains(where: { $0.intersects(box) }) else { continue }
                        guard result.count < limit else { throw exceeded }
                        result.append(Hit(page:sheet.id,box:box,turns:0,ocr:true))
                    }
                }
            }
        }
        try snapshot.validate()
        try Task.checkCancellation()
        return result
    }
}

extension Desk {
    func openSearch() {
        guard busy == nil, !home else { return }
        if tool == .sheetRows { focusRowSearch=UUID();return }
        let query = selectedQuery
        window?.makeFirstResponder(nil)
        changeTool(.find)
        if let query {
            find = PageSearch()
            find.term = query
            searchPages()
        } else { focusSearch = UUID() }
    }

    func searchPages() {
        guard busy == nil, tool == .find, !find.needle.isEmpty else { return }
        window?.makeFirstResponder(nil)
        find.clear()
        let options = find
        busy = "正在查找…"
        Task { [self] in
            defer { busy = nil }
            do {
                let batch = try job().pages
                let total = batch.count
                let update: @Sendable (Int) -> Void = { [weak self] i in
                    if i == 1 || i == total || i % max(1,total/100) == 0 {
                        Task { @MainActor [weak self] in
                            if self?.busy != nil, self?.canCancel == true { self?.busy = "正在查找  \(i) / \(total)" }
                        }
                    }
                }
                let hits = try await background { try options.locate(in:batch, progress:update) }
                find.hits = hits
                find.searched = true
                nextHit(0)
            } catch is CancellationError { toast("已停止") }
            catch { self.error = error.localizedDescription }
        }
    }
    func nextHit(_ step: Int) {
        let n = find.hits.count
        guard n > 0 else { return }
        find.cursor = (find.cursor + (step % n) + n) % n
        if let hit = find.current { selected = hit.page }
    }
    func applyFound(_ kind: NoteKind, all: Bool, original:Bool = false) {
        guard busy == nil, tool == .find, let current = find.current,
              kind.isMarkup || kind == .rewrite || kind == .cover else { return }
        let items = all ? find.hits : [current]
        let text = find.replacement.trimmingCharacters(in:.whitespacesAndNewlines)
        if kind == .rewrite && (text.isEmpty || items.contains(where:\.ocr)) { return }
        if kind == .rewrite && original {
            replaceMatches(items,focused:current)
            return
        }
        let grouped = Dictionary(grouping:items,by:\.page)
        var edited = pages
        var lastID: UUID?
        for index in pages.indices {
            guard let matches = grouped[pages[index].id] else { continue }
            var notes = edited[index].notes
            let crop = edited[index].crop
            for hit in matches {
                let rect = hit.box
                let margin: CGFloat = kind == .cover ? 0.003 : 0.0004
                let box = rect.insetBy(dx:-margin,dy:-margin).intersection(crop)
                let note = PageNote(kind:kind,box:box,color:kind.defaultColor,
                                    value:kind == .rewrite ? text : "",turns:hit.turns)
                notes.append(note)
                if hit.id == current.id { lastID = note.id }
            }
            edited[index].notes = notes
        }
        guard let lastID else { return }
        checkpoint()
        pages = edited
        selected = current.page
        activeNote = lastID
        toast("已\(kind.rawValue) \(items.count) 处 · ⌘Z 撤销")
    }
}
