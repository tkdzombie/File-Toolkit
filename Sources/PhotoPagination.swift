import Foundation

extension Sheet {
    var isPaginatedPhoto:Bool {
        !isPicture && editedIndex != nil && Tool.pictures.contains(fileGroup.pathExtension.lowercased())
    }
}

extension ScrollPages {
    static func expand(_ pages:[Sheet],paper:LayoutPaper,margin:CGFloat,automatic:Bool = false,
                       in folder:URL) throws -> [UUID:[Sheet]] {
        let snapshot = try InputSnapshot(pages)
        let fm = FileManager.default
        var result = [UUID:[Sheet]]()
        let size = paper.size
        let aspect = (size.height-2*margin)/(size.width-2*margin)
        for sheet in pages where sheet.isPicture {
            try Task.checkCancellation()
            try autoreleasepool {
                let source = try PDFEngine.dimensions(sheet)
                let ratio = max(source.width,source.height)/min(source.width,source.height)
                // Keep ordinary 16:9, 19.5:9 and 21:9 screenshots intact when
                // the preset runs unattended. A manual request is explicit.
                if ratio <= aspect || (automatic && ratio < 2.4) { return }
                try fm.createDirectory(at:folder,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
                let file = folder.appendingPathComponent(sheet.id.uuidString+".pdf")
                let parts = try write(sheet,paper:paper,margin:margin,to:file)
                guard parts.count > 1 else { try fm.removeItem(at:file); return }
                guard let stamp = try FileStamp(file), let input = try FileStamp(sheet.source) else {
                    throw DeskError("图片已变化，请重新打开。")
                }
                result[sheet.id] = parts.indices.map { index in
                    var page = Sheet(source:file,index:index)
                    page.revision = stamp
                    page.convertedFrom = sheet.convertedFrom ?? (sheet.source,input)
                    page.parentSource = sheet.fileGroup
                    page.editedIndex = sheet.originalIndex
                    if index == 0 {
                        page.bookmarks=sheet.bookmarks
                        page.hiddenBookmarks=sheet.hiddenBookmarks
                        page.chapterEdited=sheet.chapterEdited
                    }
                    return page
                }
            }
        }
        try snapshot.validate()
        try Task.checkCancellation()
        return result
    }
}

extension Desk {
    func paginatePhotos() {
        guard busy == nil, !home, hasImages else { return }
        window?.makeFirstResponder(nil)
        busy = "正在识别分页位置…"
        Task {
            defer { busy = nil }
            do { try await expandPhotos(automatic:false) }
            catch is CancellationError { toast("已停止") }
            catch { self.error = error.localizedDescription }
        }
    }

    func expandPhotos(automatic:Bool) async throws {
        let indices = try PageSelection.parse(options.range,count:pages.count)
        let chosen = indices.map { pages[$0] }
        let paper:LayoutPaper = options.paper == .letter ? .letter : .a4
        let margin = options.margin
        let output = temp.appendingPathComponent(UUID().uuidString,isDirectory:true)
        var adopted = false
        defer { if !adopted { try? FileManager.default.removeItem(at:output) } }
        busy = "正在识别分页位置…"
        let pieces = try await background { try ScrollPages.expand(chosen,paper:paper,margin:margin,automatic:automatic,in:output) }
        guard !pieces.isEmpty else {
            if !automatic { toast("所选范围没有需要分页的长图") }
            return
        }
        var updated = [Sheet](), mapping = [UUID:Range<Int>]()
        var first:UUID?
        for sheet in pages {
            let start = updated.count
            if let parts = pieces[sheet.id] {
                if first == nil { first = parts.first?.id }
                updated.append(contentsOf:parts)
            } else { updated.append(sheet) }
            mapping[sheet.id] = start..<updated.count
        }
        let range: String
        if options.range.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty { range = "" }
        else {
            range = chosen.flatMap { sheet in (mapping[sheet.id] ?? (0..<0)).map { String($0+1) } }
                .joined(separator:",")
            _ = try PageSelection.parse(range,count:updated.count)
        }
        checkpoint()
        pages = updated
        selected = first
        rangeAnchor = nil
        options.range = range
        zoom = 1
        adopted = true
        if !automatic { toast("已分为 \(pieces.values.reduce(0) { $0 + $1.count }) 页 · ⌘Z 撤销") }
    }
}
