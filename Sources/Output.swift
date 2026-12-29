import AppKit
import PDFKit

struct DeskError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

extension Sheet {
    var isSVG: Bool { source.pathExtension.lowercased() == "svg" }
    var isPicture: Bool { Tool.pictures.contains(source.pathExtension.lowercased()) }
    mutating func rotateClockwise() {
        let box = crop
        let region = quad
        turns = (turns + 1) % 4
        for i in notes.indices { notes[i].rotate() }
        crop = CGRect(x: max(0, 1 - box.maxY), y: box.minX, width: box.height, height: box.width)
        quad = region?.rotated
    }
    static var full: CGRect { CGRect(x: 0, y: 0, width: 1, height: 1) }
    var fullPage: Sheet { var copy = self; copy.crop = Sheet.full; return copy }
    var hasCrop: Bool { crop != Sheet.full }
}

enum PageSelection {
    static func example(_ count:Int) -> String {
        switch count {
        case ...1: return "1"
        case 2: return "2"
        case 3,4: return "1,3"
        default: return "1,3-5"
        }
    }
    static func splitExample(_ count:Int) -> String {
        switch count {
        case ...1: return "1"
        case 2: return "1,2"
        case 3: return "1+3,2"
        case 4,5: return "1-2,4"
        default: return "1-3,4+6"
        }
    }

    /// User input is 1-based, in output order. Reject invalid and out-of-bounds ranges.
    static func parse(_ string: String, count: Int) throws -> [Int] {
        guard count >= 0, string.utf8.count <= max(65_536,min(count,1_000_000)*12) else {
            throw DeskError("页码过长，请分批导出。")
        }
        let text = string.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { return Array(0..<count) }
        let value = text.folding(options:.widthInsensitive,locale:nil)
            .replacingOccurrences(of:"、",with:",").replacingOccurrences(of:"–",with:"-")
            .replacingOccurrences(of:"—",with:"-")
        var remaining = IndexSet(integersIn:0..<count), result = [Int]()
        let error = DeskError("页码应介于 1 和 \(count) 之间。可输入 \(example(count))，留空表示全部页面。")
        for part in value.split(separator: ",", omittingEmptySubsequences: false) {
            let pair = part.split(separator:"-",maxSplits:2,omittingEmptySubsequences:false)
                .map { $0.trimmingCharacters(in:.whitespacesAndNewlines) }
            guard pair.count == 1 || pair.count == 2, !pair[0].hasPrefix("+"), !pair[pair.count-1].hasPrefix("+"),
                  let start = Int(pair[0]), let end = Int(pair[pair.count-1]),
                  start > 0, end >= start, end <= count else { throw error }
            // Visit pages just once even when pasted ranges overlap heavily.
            let range = (start-1)..<end
            for part in remaining.rangeView(of:range) { result.append(contentsOf:part) }
            remaining.remove(integersIn:range)
        }
        guard !result.isEmpty else { throw error }
        return result
    }
}

enum Grouping: String, CaseIterable, Codable {
    case together = "合成一份", perSource = "按文件", perPage = "按页"
}
enum PictureFormat: String, CaseIterable, Codable { case jpg = "JPG", png = "PNG" }

struct ExportOptions: Equatable {
    var assembly=AssemblyOptions()
    var excerpts = ExcerptOptions()
    var delivery = PDFDelivery()
    var officeFamily: OfficeFamily = .modern
    var slim=OfficeSlimOptions()
    var preserveOffice = true
    var wordLayout = WordLayout.flow
    var flatten = false
    var compare = CompareOptions()
    var scan = ScanOptions()
    var photo = PhotoOptions()
    var cutout = CutoutOptions()
    var cards = CardOptions()
    var numericCells = false
    var worksheets = WorksheetOptions()
    var editableSlides = false
    var forceOCR = false
    var layout = LayoutOptions()
    var slice = SliceOptions()
    var clipToPixels = false
    var password = ""
    var confirmation = ""
    var validPassword: Bool { passwordIssue == nil }
    var passwordIssue: String? {
        if password.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "请输入打开密码。" }
        if password.utf8.count > 127 { return "密码不能超过 127 个 UTF-8 字节。" }
        if password.rangeOfCharacter(from: .controlCharacters.union(.newlines)) != nil ||
            password.unicodeScalars.contains(where: { $0.value > 0xffff }) {
            return "系统阅读器可能不支持此字符，请移除表情或特殊字符。"
        }
        if !password.utf8.elementsEqual(confirmation.utf8) { return "两次输入的密码不同。" }
        return nil
    }
    var paper: PaperSize = .original
    var margin: CGFloat = 0
    var join: JoinMode = .vertical
    var gap: CGFloat = 0
    var grouping: Grouping = .together
    var format: PictureFormat = .jpg
    var pixels = 2400
    var range = ""
    var splitSize = 1
    var splitLimitKB = 5_000
    var splitMode: SplitMode = .size
    var bookmarkDepth=1
    var parts = ""
    var partsCount = 2
    var bookmarkSources = false
    var compression = 1
    var pdfLimitKB = 1_000
    var compressionValid: Bool {
        (-1...3).contains(compression) && (compression != 3 || (1...1_000_000).contains(pdfLimitKB))
    }
    var mark = MarkOptions()
}

struct OutputName: Hashable {
    let tool: Tool
    let suggestion: String
    let folder: Bool
}

struct ExportJob {
    let pages: [Sheet]
    let tool: Tool
    let options: ExportOptions
    let originals: [URL: URL]
    var review: TextComparison?
    var compressed: CompressionPreview?
    var media: MediaSelection?
    var assembly:AssemblyInfo?
    var rowExport:RowExport?
    var tableRows = [UUID:[[String]]]()
    var areaPageNumber:Int?

    var suffix: String {
        switch tool {
        case .docx, .xlsx, .pptx, .csv, .html, .rtf: return tool.rawValue
        case .sheetRows: return "xlsx"
        case .officeFormat,.officeSlim,.officeAssembly:
            return pages.first.flatMap { officeOutput($0)?.rawValue } ?? "Office"
        case .markdown: return "md"
        case .text: return "txt"
        case .codes: return "csv"
        case .highlights: return options.excerpts.format.rawValue
        case .compare: return "html"
        case .extract, .cutout: return "png"
        case .resize: return options.photo.codec.rawValue.lowercased()
        case .raster, .longImage: return options.format.rawValue.lowercased()
        default: return "pdf"
        }
    }
    var sizedParts:Bool { tool == .split && options.splitMode == .bytes }
    private var requiresFolder: Bool { tool == .extract || splitsOffice || separateRows || sizedParts }
    var producesFolder: Bool { requiresFolder || groups.count > 1 }
    var outputName: OutputName {
        let batches = groups
        let folder = requiresFolder || batches.count > 1
        return OutputName(tool: tool, suggestion: folder ? folderName : name(batches.first ?? [], number: 0), folder: folder)
    }
    private var folderName: String {
        if separateRows, let rowExport {
            let stem = rowExport.primary.deletingPathExtension().lastPathComponent
            return OfficeAssembly.safeName(stem) + "-" + rowExport.mode.rawValue
        }
        if splitsOffice {
            let files = bySource
            let stem = files.count == 1 ? files.first?.first.map { base($0) } : nil
            return OfficeAssembly.safeName(stem ?? suffix.uppercased()) + "-拆分"
        }
        if sizedParts || tool == .extract { return tool.title }
        if tool == .officeFormat { return tool.title + "-" + options.officeFamily.name }
        return tool.pdfOutput || tool == .officeSlim ? tool.title : tool.title + "-" + suffix.uppercased()
    }
    func original(_ page: Sheet) -> URL { originals[page.fileGroup] ?? page.fileGroup }
    private func base(_ page: Sheet) -> String { original(page).deletingPathExtension().lastPathComponent }
    var bySource: [[Sheet]] {
        var order = [URL]()
        var files = [URL: [Sheet]]()
        for page in pages {
            if files[page.fileGroup] == nil { order.append(page.fileGroup) }
            files[page.fileGroup, default: []].append(page)
        }
        return order.compactMap { files[$0] }
    }
    var groups: [[Sheet]] {
        guard !pages.isEmpty else { return [] }
        if tool.composite { return options.grouping == .perSource ? bySource : [pages] }
        if tool.comparison || tool == .highlights || tool == .officeAssembly || tool == .sheetRows { return [pages] }
        if tool == .split { return (try? splitGroups()) ?? [] }
        if tool == .officeFormat || tool == .officeSlim { return bySource }
        if tool.perPageOnly || options.grouping == .perPage { return pages.map { [$0] } }
        if options.grouping == .perSource { return bySource }
        return [pages]
    }
    func name(_ batch: [Sheet], number: Int) -> String {
        guard let first = batch.first else { return "导出." + suffix }
        let stem = base(first)
        if let n = areaPageNumber { return Self.fittedName(stem + "-第\(n)页-选区." + suffix) }
        let many = batch.contains { $0.fileGroup != first.fileGroup }
        let page = String(format: "%03d", number + 1)
        let label: String
        if tool == .compare { label = stem + "-文字比对" }
        else if tool == .sheetRows {
            label=(rowExport?.primary.deletingPathExtension().lastPathComponent ?? stem)+"-"+(rowExport?.mode.rawValue ?? "汇总")
        }
        else if tool == .officeAssembly { label=stem+"-合并" }
        else if tool == .highlights { label = stem + "-重点" }
        else if tool == .visual { label = stem + "-页面比对" }
        else if tool == .codes { label = stem + "-条码" + (options.grouping == .perPage ? "-" + page : "") }
        else if tool == .cutout {
            label = stem + "-抠图" + (pages.count > 1 ? "-" + page : "")
        } else if tool == .resize {
            label = stem + (pages.count > 1 ? "-" + page : "-调整")
        } else if tool == .split && options.splitMode == .bookmarks {
            label = stem + "-" + page + Chapters.filename(first.exportTitle(visibleOnly:options.clipToPixels))
        } else if tool == .raster || tool == .split || (options.grouping == .perPage && !tool.composite && tool != .officeSlim && tool != .officeFormat) {
            label = stem + "-" + page
        } else if tool == .join { label = stem + "-拼接" }
        else if tool == .officeSlim { label=stem+"-瘦身" }
        else if tool == .layout { label = stem + "-" + options.layout.pattern.rawValue.replacingOccurrences(of: " ", with: "") }
        else if tool == .slice { label = stem + "-分割" }
        else if tool == .scan { label = stem + "-扫描" }
        else if tool == .cards { label = stem + "-排版" }
        else if tool == .annotate { label = stem + "-签注" }
        else if tool == .edit { label = stem + "-编辑" }
        else if tool == .form { label = stem + (options.flatten ? "-固定表单" : "-填写") }
        else if tool == .outline { label = stem + "-书签" }
        else if tool == .find { label = stem + "-修订" }
        else if tool == .redact { label = stem + "-已遮盖" }
        else if tool == .longImage { label = stem + "-长图" }
        else if tool == .protect { label = stem + "-加密" }
        else if tool == .clean { label = stem + "-清理" }
        else if tool == .compress { label = stem + "-压缩" }
        else if tool == .searchable { label = stem + "-OCR" }
        else if tool == .mark { label = stem + (options.mark.hasWatermark ? "-水印" : options.mark.numbered ? "-页码" : "-页眉页脚") }
        else if !tool.pdfOutput { label = stem }
        else if many { label = stem + "-合并" }
        else if batch.contains(where: { $0.hasCrop }) { label = stem + "-裁剪" }
        else if original(first).pathExtension.lowercased() == "pdf" { label = stem + "-整理" }
        else { label = stem }
        let ext = (tool == .officeFormat || tool == .officeSlim) ? (officeOutput(first)?.rawValue ?? suffix) : suffix
        // Repeated edits use “稿件-签注 (2)”. Preserve other operation names.
        if ext=="pdf" || tool == .officeSlim, tool != .split, options.grouping != .perPage, label.hasPrefix(stem+"-") {
            let operation=String(label.dropFirst(stem.count))
            let base=stem.replacingOccurrences(of:#" \([0-9]+\)$"#,with:"",options:.regularExpression)
            if base.hasSuffix(operation) { return Self.fittedName(base+"."+ext) }
        }
        return Self.fittedName(label + "." + ext)
    }

    // Keep the converter's bookmarks, links and document structure for plain Word exports.
    func wholeDocument(_ batch: [Sheet]) -> URL? {
        guard !tool.composite, !(options.clipToPixels && tool.supportsClip), let first = batch.first,
              first.source.pathExtension.lowercased() == "pdf",
              batch.enumerated().allSatisfy({ index, page in
                  page.source == first.source && page.index == index && page.turns == 0 && !page.hasCrop && page.notes.isEmpty
              }),
              CGPDFDocument(first.source as CFURL)?.numberOfPages == batch.count else { return nil }
        return first.source.resolvingSymlinksInPath()
    }

    /// Write to a fresh staging location before publishing. A batch gets its own new folder.
    func execute(to destination: URL, replace: Bool = false, ordered: ([String]) -> Void = { _ in },
                 progress: (Int, Int) -> Void) throws -> URL {
        let selection = try ExportSelection(destination, folder: producesFolder, replace: replace)
        return try execute(to: selection, ordered: ordered, progress: progress)
    }

    func execute(to selection: ExportSelection, ordered: ([String]) -> Void, progress: (Int, Int) -> Void) throws -> URL {
        let batches = tool == .split ? try splitGroups() : groups
        if tool == .officeSlim { try validateSlim() }
        guard !batches.isEmpty, !pages.isEmpty else { throw DeskError("请先添加要导出的页面。") }
        if let deliveryIssue { throw DeskError(deliveryIssue) }
        if tool == .redact && !pages.contains(where: \.hasVisibleCover) { throw DeskError("未选中要遮盖的信息。") }
        let fm = FileManager.default
        let folder = requiresFolder || batches.count > 1
        guard selection.folder == folder else { throw DeskError("导出方式已改变，请重新选择保存位置。") }
        var inputs = Set(originals.values)
        for page in pages {
            inputs.insert(page.source)
            if let source = page.parentSource { inputs.insert(source) }
            if let source = page.convertedFrom?.0 { inputs.insert(source) }
        }
        let location = try ExportDestination(selection, inputs: inputs)
        let snapshot = try InputSnapshot(pages)
        try compressed?.validate(self)
        let staging = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: selection.target, create: true)
        defer { try? fm.removeItem(at: staging) }
        let output = staging.appendingPathComponent("results", isDirectory: true)
        try fm.createDirectory(at: output, withIntermediateDirectories: true)
        if tool == .sheetRows {
            guard let rowExport else { throw DeskError("请先预览表格结果。") }
            let names=try rowExport.save(self,into:output,progress:progress)
            try snapshot.validate()
            try Task.checkCancellation()
            if separateRows {
                let url=try location.publish(output,folderName:folderName)
                ordered(names)
                return url
            }
            return try location.publish(output.appendingPathComponent(names[0]),folderName:tool.title)
        }
        if tool == .officeAssembly {
            let sources=try assemblySources()
            if splitsOffice {
                guard let assembly,!assembly.selected.isEmpty else { throw DeskError("请先勾选要导出的文件。") }
                let names=try assembly.save(self,into:output,progress:progress)
                try snapshot.validate()
                let published=try location.publish(output,folderName:folderName)
                ordered(names)
                return published
            }
            let joined=output.appendingPathComponent("combined."+suffix)
            try OfficeAssembly.merge(sources,to:joined,progress:progress)
            try snapshot.validate()
            return try location.publish(joined,folderName:tool.title)
        }
        if sizedParts {
            let names = try splitByBytes(batches,in:staging,output:output,progress:progress)
            try snapshot.validate()
            try Task.checkCancellation()
            let published = try location.publish(output,folderName:tool.title)
            ordered(names)
            return published
        }
        if tool == .extract {
            let selection=try media ?? MediaSelection(MediaCollection(self,progress:progress))
            let names=try selection.write(self,to:output,progress:progress)
            try snapshot.validate()
            try Task.checkCancellation()
            let published=try location.publish(output,folderName:tool.title)
            ordered(names)
            return published
        }
        // qpdf can stream all parts in one pass. Use this only on an intact
        // source, leaving selection, rotation and crop to the full renderer.
        let prepared: [UUID:URL]
        let splitSpace: Scratch?
        if tool == .split && options.splitMode == .size && batches.count > 1 {
            let scratch = try Scratch()
            splitSpace = scratch
            do { prepared = try prepareParts(in:scratch) }
            catch { scratch.clean(); throw error }
        } else { splitSpace = nil; prepared = try prepareOffice(batches,in:staging) }
        defer { splitSpace?.clean() }
        var last: URL?
        var names = [String]()
        var parts: [URL: Int] = [:]
        for (i, batch) in batches.enumerated() {
            try Task.checkCancellation()
            if tool != .highlights { progress(i + 1, batches.count) }
            try autoreleasepool {
                var number = i
                if tool == .split, let source = batch.first?.fileGroup {
                    number = parts[source, default: 0]
                    parts[source] = number + 1
                }
                let path = Self.available(in: output, name: name(batch, number: number))
                if tool == .officeSlim,let page=batch.first {
                    if let sample=compressed?.officeFiles[page.id] {
                        try fm.copyItem(at:sample,to:path)
                    } else {
                        try OfficeSlim.write(original(page),to:path,options:options.slim) { item,count in
                            if batches.count==1 { progress(item,count) }
                        }
                    }
                } else if tool == .highlights {
                    try exportExcerpts(to:path,progress:progress)
                } else if tool == .compress, let compressed, let page = batch.first,
                   let sample = compressed.pages[page.id] {
                    try fm.copyItem(at:sample.source,to:path)
                } else if let page = batch.first, let part = prepared[page.id] {
                    if tool == .split,shouldPreserveBookmarks(batch) {
                        try Chapters.write(outlineRows(batch),from:part,to:path)
                    } else { try fm.moveItem(at:part,to:path) }
                } else { try write(batch, to: path) }
                if tool.pdfOutput {
                    let count = outputCount(batch)
                    if protectsOutput {
                        guard let pdf = PDFDocument(url: path), pdf.isEncrypted, pdf.isLocked,
                              pdf.unlock(withPassword: options.password), pdf.pageCount == count else {
                            throw DeskError("无法验证加密文件，请更换密码重试。")
                        }
                    } else if CGPDFDocument(path as CFURL)?.numberOfPages != count {
                        throw DeskError("导出 PDF 页数异常。")
                    }
                }
                guard Self.bytes(path) > 0 else {
                    throw DeskError("生成的文件为空。")
                }
                last = path
                names.append(path.lastPathComponent)
            }
        }
        try Task.checkCancellation()
        guard let file = last else { throw DeskError("没有可导出的文件。") }
        try compressed?.validate()
        try snapshot.validate()
        let published = try location.publish(folder ? output : file, folderName: folderName)
        if folder { ordered(names) }
        return published
    }
    private func prepareParts(in space: Scratch) throws -> [UUID:URL] {
        var paths = [UUID:URL]()
        let n = options.splitSize
        for (i,file) in bySource.enumerated() where file.count > n {
            guard let source = wholeDocument(file) else { continue }
            guard try PDFEngine.openPDF(source).pageCount == file.count else { throw DeskError("原件页数有变，请重新导入。") }
            let dir = space.url(String(i))
            let manager = FileManager.default
            try manager.createDirectory(at:dir,withIntermediateDirectories:false)
            let stem = dir.appendingPathComponent("pages-%d.pdf")
            try LocalPDF.run([source.path,"--split-pages=\(n)",stem.path])
            let pieces = try manager.contentsOfDirectory(at:dir,includingPropertiesForKeys:nil)
            var seen = Set<Int>()
            for url in pieces {
                try Task.checkCancellation()
                let parts = url.deletingPathExtension().lastPathComponent.split(separator:"-")
                guard parts.count >= 2, let start = Int(parts[1]), start > 0, start <= file.count,
                      (start-1).isMultiple(of:n), seen.insert(start).inserted else { throw DeskError("拆分页序异常。") }
                paths[file[start-1].id] = url
            }
            guard pieces.count == (file.count - 1)/n + 1 else { throw DeskError("拆分数量有误。") }
        }
        return paths
    }
    private static func fittedName(_ name: String, number: Int = 1) -> String {
        let clean = (name as NSString).lastPathComponent
        let ext = (clean as NSString).pathExtension
        let end = (number == 1 ? "" : " (\(number))") + (ext.isEmpty ? "" : "." + ext)
        let stem = (clean as NSString).deletingPathExtension
        var base = ""
        let limit = max(1, 240 - end.utf8.count)
        for char in stem {
            if base.utf8.count + char.utf8.count > limit { break }
            base.append(char)
        }
        if base.isEmpty || base == "." || base == ".." || base == "/" { base = "导出" }
        return base + end
    }
    static func available(in directory: URL, name: String) -> URL {
        var n = 1
        while true {
            let candidate = directory.appendingPathComponent(fittedName(name, number: n), isDirectory: false)
            if (try? FileStamp(candidate)) == nil { return candidate }
            n += 1
        }
    }
}

extension ExportJob {
    func outputCount(_ batch: [Sheet]) -> Int {
        switch tool {
        case .join, .longImage: return 1
        case .visual: return comparisonSides?.count ?? 0
        case .layout: return options.layout.plan(batch.count).count
        case .cards: return options.cards.layout(batch.count).count
        case .slice: return batch.count * options.slice.frames.count
        default: return batch.count
        }
    }
    var inputBytes: Int64 {
        Set(pages.map(\.source)).reduce(0) { total, file in total + Self.bytes(file) }
    }
    static func bytes(_ url: URL) -> Int64 {
        Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
    }
    func automaticDestination(in directory: URL, named: String? = nil) throws -> URL {
        let batches = groups
        guard let first = batches.first, !first.isEmpty else { throw DeskError("没有可导出的页面。") }
        guard FileManager.default.isWritableFile(atPath: directory.path) else {
            throw DeskError("无法写入“\(directory.lastPathComponent)”。请改选保存位置。")
        }
        if producesFolder { return directory }
        return Self.available(in: directory, name: named ?? name(first, number: 0))
    }

    private func grids(_ batch: [Sheet]) throws -> [[[String]]] {
        if tablesOnly {
            return try batch.map { page in
                guard let rows = tableRows[page.id] else { throw DeskError("请先完成表格识别。") }
                return rows
            }
        }
        // A complete, unedited CSV/TSV should never lose quoted newlines or
        // identifiers by round-tripping through the preview's printed columns.
        if let table = batch.first?.table, batch.allSatisfy({ $0.correction == nil }),
           !options.forceOCR, wholeDocument(batch) != nil { return [table] }
        return try TextEngine.grids(batch, forceOCR: options.forceOCR)
    }
    func printProof(in scratch: Scratch) throws -> URL {
        guard tool.printable && !pages.isEmpty else { throw DeskError("请选择 PDF 输出工具。") }
        let inputs = try InputSnapshot(pages)
        for file in Set(pages.map(\.source)) where file.pathExtension.lowercased() == "pdf" {
            guard PDFDocument(url:file)?.allowsPrinting == true else { throw DeskError("文档限制打印。") }
        }
        let output = scratch.url("File Toolkit.pdf")
        let all = groups
        var results = [Sheet]()
        for (i,batch) in all.enumerated() {
            let path = all.count == 1 ? output : scratch.url("piece-\(i).pdf")
            try autoreleasepool {
                try write(batch,to:path,printing:true)
                let made = try PDFEngine.load(path)
                guard made.count == outputCount(batch) else { throw DeskError("请检查导出页数。") }
                results.append(contentsOf:made)
            }
        }
        if all.count > 1 { try LocalPDF.assemble(results,to:output) }
        try inputs.validate()
        try Task.checkCancellation()
        return output
    }

    private func write(_ batch:[Sheet],to path:URL,printing:Bool = false) throws {
        guard tool.supportsDelivery, options.delivery.active else { return try writeBase(batch,to:path) }
        let scratch = try Scratch()
        defer { scratch.clean() }
        let base:URL
        if ![.layout,.cards,.slice].contains(tool), let original = wholeDocument(batch) { base = original }
        else {
            base = scratch.url("base.pdf")
            try writeBase(batch,to:base)
        }
        try deliver(base,to:path,printing:printing)
    }
    private func shouldPreserveBookmarks(_ batch:[Sheet]) -> Bool {
        guard tool == .organize || tool == .split,!options.clipToPixels,!sizedParts,
              !batch.contains(where:\.covered) else { return false }
        if batch.contains(where:\.chapterEdited) { return true }
        return batch.contains(where:{ !$0.bookmarks.isEmpty }) && wholeDocument(batch)==nil
    }
    private func writeBase(_ batch: [Sheet], to path: URL) throws {
        try Task.checkCancellation()
        if tool == .outline || shouldPreserveBookmarks(batch) || (tool == .organize && options.bookmarkSources && !options.clipToPixels &&
                                options.grouping == .together && bySource.count > 1 && !batch.contains(where:\.covered)) {
            let entries = try outlineRows(batch)
            let scratch = try Scratch()
            defer { scratch.clean() }
            let input: URL
            if let original = wholeDocument(batch) { input = original }
            else { input = scratch.url("original.pdf"); try render(batch,to:input) }
            try Chapters.write(entries,from:input,to:path)
            return
        }
        switch tool {
        case .codes:
            var lines = [["原文件","原页码","类型","内容"]]
            for page in batch {
                let codes = try autoreleasepool { try CodeEngine.read(page) }
                for code in codes {
                    lines.append([original(page).lastPathComponent,String(page.originalIndex+1),code.kind,code.value])
                }
            }
            guard lines.count > 1 else { throw DeskError("未识别到可读的条码，请检查图片清晰度或裁剪范围。") }
            try TextFormats.write([lines],as:.csv,to:path)
        case .form:
            guard let original = wholeDocument(batch) else { throw DeskError("请使用一份完整的 PDF 表单。") }
            if options.flatten { try FormDraft.flatten(original,to:path) }
            else { try FileManager.default.copyItem(at:original,to:path) }
        case .visual:
            guard let pair = comparisonSides else { throw DeskError("请导入两份文件或选择两页。") }
            try VisualComparison.write(pair,to:path,tolerance:options.compare.tolerance)
        case .compare:
            let result = try review ?? comparison()
            try result.html(onlyChanges: options.compare.changesOnly).write(to:path, atomically:true, encoding:.utf8)
        case .layout:
            try options.layout.write(batch, to: path, visibleOnly:options.clipToPixels)
        case .cards:
            try options.cards.write(batch, to: path)
        case .redact:
            try NoteExport.rasterize(batch, to: path)
        case .scan:
            try ScanEngine.write(batch, options: options.scan, to: path)
        case .resize:
            try PhotoEngine.encode(batch[0], options: options.photo).data.write(to: path, options:.withoutOverwriting)
        case .cutout:
            let image = try CutoutEngine.image(batch[0], options: options.cutout)
            let data = try PhotoEngine.data(image, codec: .png, dpi: 300, quality: 1)
            try data.write(to: path, options:.withoutOverwriting)
        case .slice:
            let pieces = try options.slice.divide(batch)
            if options.clipToPixels { try NoteExport.rasterize(pieces,to:path) }
            else { try PDFEngine.export(pieces, to: path, paper: .original, margin: 0, join: .separate, gap: 0) }
        case .crop where options.clipToPixels:
            try NoteExport.rasterize(batch,to:path)
        case .docx:
            if options.wordLayout == .flow { try TextEngine.docx(batch, to:path, forceOCR:options.forceOCR) }
            else { try OfficeWriter.wordLayout(batch, to:path, editable:options.wordLayout == .boxes, forceOCR:options.forceOCR) }
        case .xlsx:
            let tables = try grids(batch)
            let choice = options.worksheets
            try OfficeWriter.workbook(choice.join(tables),to:path,numeric:options.numericCells,
                                      collected:choice.combine && tables.count > 1,filterHeader:choice.header(tables) != nil)
        case .pptx:
            try OfficeWriter.slides(batch, to: path, editable: options.editableSlides, forceOCR: options.forceOCR)
        case .text:
            let text = try TextEngine.text(batch, forceOCR: options.forceOCR)
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw DeskError("未识别到文字。") }
            try text.write(to: path, atomically: true, encoding: .utf8)
        case .searchable:
            try TextEngine.searchable(batch, to: path, forceOCR: options.forceOCR)
        case .csv, .markdown, .html, .rtf:
            let tables = try grids(batch)
            try TextFormats.write(tables, as: tool, to: path)
        case .raster:
            var pixels = options.pixels
            if areaPageNumber != nil && batch[0].isPicture {
                let size = try PDFEngine.dimensions(batch[0])
                pixels = Int(min(CGFloat(pixels),max(1,max(size.width,size.height).rounded())))
            }
            if batch[0].isSVG {
                let size = try PDFEngine.dimensions(batch[0])
                let scale = CGFloat(max(1,min(8192,pixels))) / max(size.width,size.height)
                let grid = CGSize(width:max(1,(size.width*scale).rounded()), height:max(1,(size.height*scale).rounded()))
                let cg = try PDFEngine.raster(batch[0],size:grid,fill:false,alpha:options.format == .png)
                try writeImage(cg, to:path)
                return
            }
            let preview = try PDFEngine.preview(batch[0], maxPixels:pixels)
            guard let cg = preview.cgImage(forProposedRect: nil, context: nil, hints: nil) else { throw DeskError("无法绘制页面。") }
            try writeImage(cg, to: path)
        case .compress, .mark, .longImage, .protect, .clean:
            let input = path.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + ".pdf")
            defer { try? FileManager.default.removeItem(at: input) }
            let base: URL
            if let doc = wholeDocument(batch) { base = doc }
            else { try render(batch, to: input); base = input }
            if tool == .compress { try PDFEffects.compress(base, to: path, level: options.compression, limitKB:options.pdfLimitKB) }
            else if tool == .protect { try LocalPDF.protect(base, to: path, options: options) }
            else if tool == .clean { try LocalPDF.clean(base,to:path) }
            else if tool == .mark { try options.mark.apply(base, to: path) }
            else { try writeLongImage(base, to: path) }
        default:
            if let doc = wholeDocument(batch) { try FileManager.default.copyItem(at: doc, to: path) }
            else { try render(batch, to: path) }
        }
    }

    func render(_ batch: [Sheet], to path: URL) throws {
        try PDFEngine.export(batch, to: path, paper: options.paper, margin: options.margin,
                             join: tool.composite ? options.join : .separate, gap: options.gap,
                             visibleOnly:options.clipToPixels && tool.supportsClip)
    }
    private func writeImage(_ image: CGImage, to url: URL) throws {
        let bitmap = NSBitmapImageRep(cgImage: image)
        guard let data = bitmap.representation(using: options.format == .png ? .png : .jpeg, properties: [.compressionFactor: 0.94]) else {
            throw DeskError("编码失败，请降低图片尺寸。")
        }
        try data.write(to: url, options: .atomic)
    }
    private func writeLongImage(_ url: URL, to target: URL) throws {
        guard let document = CGPDFDocument(url as CFURL), let page = document.page(at: 1) else { throw DeskError("无法拼接图片。") }
        let box = page.getBoxRect(.mediaBox)
        let cross = options.join == .vertical ? box.width : box.height
        let scale = min(CGFloat(options.pixels) / cross, 30_000 / max(box.width, box.height),
                        sqrt(42_000_000 / (box.width * box.height)))
        let w = max(1, Int((box.width * scale).rounded())), h = max(1, Int((box.height * scale).rounded()))
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
            throw DeskError("长图过大，请分段导出。")
        }
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.scaleBy(x: scale, y: scale)
        ctx.interpolationQuality = .high
        ctx.drawPDFPage(page)
        guard let cg = ctx.makeImage() else { throw DeskError("无法生成长图。") }
        try writeImage(cg, to: target)
    }
}
