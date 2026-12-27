import Foundation

/// A strict allowlist. Never serialize ExportOptions, paths, text, page selections,
/// words to find, document annotations or credentials.
private enum DragSetting: Codable, Equatable {
    case paper(PaperSize,CGFloat,Grouping)
    case paginated(PaperSize,CGFloat,Grouping)
    case organize(PaperSize,CGFloat,Grouping,Bool)
    case join(JoinMode,CGFloat,PaperSize,CGFloat,Grouping)
    case longImage(JoinMode,CGFloat,PictureFormat,Int,PaperSize,CGFloat,Grouping)
    case image(PictureFormat,Int)
    case resize(PhotoOptions)
    case layout(LayoutOptions,Grouping)
    case slice(SliceOptions,Grouping)
    case cards(CardOptions,Grouping)
    case cutout(CutoutOptions)
    case scan(ScanOptions,Grouping)
    case compress(Int,Int,Grouping)
    case split(SplitMode,Int)
    case office(OfficeFamily)
    case slim(OfficeSlimOptions)
    case word(WordLayout,Grouping,Bool,Bool)
    case excel(WorksheetOptions,Grouping,Bool,Bool,Bool)
    case csv(Grouping,Bool,Bool)
    case text(Grouping,Bool,Bool,Bool,Bool)
    case group(Grouping)
    case excerpts(ExcerptOptions)

    static func capture(_ tool:Tool, _ o:ExportOptions) -> Self? {
        func space(_ n:CGFloat) -> Bool { (0...72).contains(n) }
        let known = [1200,1800,2400,3600,4800].contains(o.pixels)
        switch tool {
        case .photo, .word:
            return space(o.margin) ? .paper(o.paper,o.margin,o.grouping) : nil
        case .organize:
            return space(o.margin) ? .organize(o.paper,o.margin,o.grouping,o.bookmarkSources) : nil
        case .join:
            guard space(o.gap), space(o.margin), o.join != .separate, o.grouping != .perPage else { return nil }
            return .join(o.join,o.gap,o.paper,o.margin,o.grouping)
        case .longImage:
            guard known, space(o.gap), space(o.margin), o.join != .separate, o.grouping != .perPage else { return nil }
            return .longImage(o.join,o.gap,o.format,o.pixels,o.paper,o.margin,o.grouping)
        case .raster: return known ? .image(o.format,o.pixels) : nil
        case .resize:
            return o.photo.valid && (0.18...1).contains(o.photo.quality) ? .resize(o.photo) : nil
        case .layout:
            return o.layout.problem == nil ? .layout(o.layout,o.grouping) : nil
        case .slice:
            return o.slice.valid && (0.05...0.95).contains(o.slice.cutX) && (0.05...0.95).contains(o.slice.cutY) ? .slice(o.slice,o.grouping) : nil
        case .cards:
            return (1...60).contains(o.cards.copies) ? .cards(o.cards,o.grouping) : nil
        case .cutout:
            return o.cutout.mode != .manual && (0.01...0.58).contains(o.cutout.tolerance) ? .cutout(o.cutout) : nil
        case .scan: return (0...1).contains(o.scan.strength) ? .scan(o.scan,o.grouping) : nil
        case .compress: return o.compressionValid ? .compress(o.compression,o.compression == 3 ? o.pdfLimitKB : 1000,o.grouping) : nil
        case .split:
            if o.splitMode == .bytes {
                return (1...1_000_000).contains(o.splitLimitKB) ? .split(.bytes,o.splitLimitKB):nil
            }
            guard o.splitMode != .ranges else { return nil }
            if o.splitMode == .bookmarks { return (1...Bookmark.maxDepth).contains(o.bookmarkDepth) ? .split(.bookmarks,o.bookmarkDepth):nil }
            let n = o.splitMode == .size ? o.splitSize : o.splitMode == .equal ? o.partsCount : 1
            return (1...100_000).contains(n) ? .split(o.splitMode,n) : nil
        case .officeFormat: return .office(o.officeFamily)
        case .officeSlim: return o.slim.valid ? .slim(o.slim) : nil
        case .docx: return .word(o.wordLayout,o.grouping,o.forceOCR,o.preserveOffice)
        case .xlsx: return .excel(o.worksheets,o.grouping,o.forceOCR,o.numericCells,o.preserveOffice)
        case .csv: return .csv(o.grouping,o.forceOCR,o.worksheets.tablesOnly)
        case .text, .markdown, .rtf, .html, .pptx, .searchable:
            return .text(o.grouping,o.forceOCR,tool == .xlsx && o.numericCells,tool == .pptx && o.editableSlides,o.preserveOffice)
        case .clean: return .group(o.grouping)
        case .highlights: return o.excerpts.credit ? nil : .excerpts(o.excerpts)
        default: return nil
        }
    }
    func apply(to options:inout ExportOptions) {
        switch self {
        case let .paper(p,m,g), let .paginated(p,m,g): options.paper=p; options.margin=m; options.grouping=g
        case let .organize(p,m,g,bookmarks):
            options.paper=p; options.margin=m; options.grouping=g; options.bookmarkSources=bookmarks
        case let .join(mode,gap,p,m,g):
            options.join=mode; options.gap=gap; options.paper=p; options.margin=m; options.grouping=g
        case let .longImage(mode,gap,format,pixels,p,m,g):
            options.join=mode; options.gap=gap; options.format=format; options.pixels=pixels
            options.paper=p; options.margin=m; options.grouping=g
        case let .image(format,pixels): options.format=format; options.pixels=pixels
        case let .resize(photo): options.photo=photo
        case let .layout(layout,g): options.layout=layout; options.grouping=g
        case let .slice(slice,g): options.slice=slice; options.grouping=g
        case let .cards(cards,g): options.cards=cards; options.grouping=g
        case let .cutout(cutout): options.cutout=cutout
        case let .scan(scan,g): options.scan=scan; options.grouping=g
        case let .compress(value,kb,g): options.compression=value; options.pdfLimitKB=kb; options.grouping=g
        case let .split(mode,n):
            options.splitMode=mode
            if mode == .size { options.splitSize=n }
            if mode == .bytes { options.splitLimitKB=n }
            if mode == .equal { options.partsCount=n }
            if mode == .bookmarks { options.bookmarkDepth=n }
        case let .office(value): options.officeFamily=value
        case let .slim(value): options.slim=value
        case let .word(mode,g,ocr,preserve):
            options.wordLayout=mode; options.grouping=g; options.forceOCR=ocr; options.preserveOffice=preserve
        case let .excel(sheets,g,ocr,numeric,preserve):
            options.worksheets=sheets; options.grouping=g; options.forceOCR=ocr
            options.numericCells=numeric; options.preserveOffice=preserve
        case let .csv(g,force,tables):
            options.grouping=g; options.forceOCR=force; options.worksheets.tablesOnly=tables
        case let .text(g,ocr,numeric,edit,preserve):
            options.grouping=g; options.forceOCR=ocr; options.numericCells=numeric
            options.editableSlides=edit; options.preserveOffice=preserve
        case let .group(g): options.grouping=g
        case let .excerpts(value): options.excerpts=value
        }
    }
}

struct DragPreset: Codable, Equatable {
    private let setting:DragSetting
    private let visibleOnly:Bool
    private let style:PDFStyle?

    var paginates: Bool {
        if case .paginated = setting { return true }
        return false
    }
    static func capture(_ tool:Tool, _ options:ExportOptions,paginate:Bool=false) -> Self? {
        guard let setting = DragSetting.capture(tool,options) else { return nil }
        // A partial preset could silently produce an unmarked or unlocked copy.
        if tool.supportsDelivery && (options.delivery.marked || options.delivery.secure) { return nil }
        let style = tool.supportsDelivery && options.delivery.active ? options.delivery.style : nil
        if paginate && tool == .photo, case let .paper(p,m,g) = setting {
            return Self(setting:.paginated(p,m,g),visibleOnly:options.clipToPixels,style:style)
        }
        return Self(setting:setting,visibleOnly:tool.supportsClip && options.clipToPixels,style:style)
    }
    func apply(to options:inout ExportOptions) {
        setting.apply(to:&options)
        // Loading a preset in an existing workspace must never undo a
        // deliberate decision to discard the hidden portions of this document.
        if visibleOnly { options.clipToPixels = true }
        if let style {
            options.delivery.style.quality = style.quality
            if style.imageOnly { options.delivery.style.imageOnly = true }
            if style.clearProperties { options.delivery.style.clearProperties = true }
        }
    }
    func valid(for tool:Tool) -> Bool {
        var options = ExportOptions()
        apply(to:&options)
        return Self.capture(tool,options,paginate:paginates) == self
    }
    static func key(_ tool:Tool) -> String { "preset.2." + tool.rawValue }
    static func fetch(from store:UserDefaults) -> [Tool:Self] {
        var saved = [Tool:Self]()
        for t in Tool.allCases {
            guard let data = store.data(forKey:key(t)), data.count < 8192,
                  let preset = try? JSONDecoder().decode(Self.self,from:data), preset.valid(for:t) else { continue }
            saved[t] = preset
        }
        return saved
    }
}
