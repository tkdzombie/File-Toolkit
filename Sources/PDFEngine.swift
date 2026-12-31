import AppKit
import ImageIO
import PDFKit
import UniformTypeIdentifiers

struct Sheet: Identifiable {
    private(set) var id = UUID()
    private(set) var source: URL
    let index: Int
    fileprivate var svgSize: CGSize?
    var revision: FileStamp?
    var convertedFrom: (URL, FileStamp)?
    var wordEngine: WordPDFEngine?
    var sourcePageCount: Int?
    var parentSource: URL?
    // Materialized edits have page index zero in their working copy. Keep
    // the original position for labels, errors and exported source references.
    var editedIndex:Int?
    var originalIndex:Int { editedIndex ?? index }
    var insertedBlank:Bool { parentSource != nil && editedIndex == nil }
    func sourceLabel(_ file:URL) -> String { insertedBlank ? "空白页" : file.lastPathComponent }
    func sourceDescription(_ file:URL) -> String {
        insertedBlank ? "空白页" : "\(file.lastPathComponent) · 原文件第 \(originalIndex+1) 页"
    }
    var bookmarks=[Bookmark]()
    var hiddenBookmarks=0
    var chapter:String? {
        get { bookmarks.first?.title }
        set {
            guard let newValue else { bookmarks=[];return }
            if bookmarks.isEmpty { bookmarks=[Bookmark(title:newValue,order:index+1)] }
            else { bookmarks[0].title=newValue }
        }
    }
    var chapterEdited = false
    // A correction belongs to a particular visible page. Any visual edit
    // invalidates it, especially a cover or a crop that hides earlier text.
    var correction: String?
    var tableCorrection:String?
    var table: [[String]]?
    var quad: ScanQuad?
    var maskEdits = [MaskStroke]()
    var notes: [PageNote] = [] { didSet { if notes != oldValue { correction = nil; tableCorrection = nil; maskEdits = [] } } }
    var fileGroup: URL { parentSource ?? source }
    var turns = 0 { didSet { if turns != oldValue { correction = nil; tableCorrection = nil; maskEdits = [] } } }
    // Normalized top-left coordinates in the rotated, visible page.
    var crop = CGRect(x: 0, y: 0, width: 1, height: 1) { didSet { if crop != oldValue { correction = nil; tableCorrection = nil; quad = nil; maskEdits = [] } } }

    init(source: URL, index: Int = 0) {
        self.source = source
        self.index = index
    }
    func revisedSource(_ file:URL,stamp:FileStamp,previous:FileStamp,changed:Bool) -> Sheet {
        var copy=self
        copy.id=UUID()
        copy.source=file
        copy.revision=stamp
        copy.parentSource=fileGroup
        copy.editedIndex=insertedBlank ? nil : originalIndex
        copy.convertedFrom=convertedFrom ?? (source,previous)
        if changed {
            copy.correction=nil
            copy.tableCorrection=nil
        }
        return copy
    }
    func duplicate() -> Self {
        var copy = self
        copy.id = UUID()
        copy.bookmarks=Bookmark.copied(bookmarks)
        let originalText = correction
        for i in copy.notes.indices { copy.notes[i].id = UUID() }
        copy.correction = originalText
        copy.tableCorrection = tableCorrection
        copy.maskEdits = maskEdits
        return copy
    }

    var isPDF: Bool { source.pathExtension.lowercased() == "pdf" }
    fileprivate var quarterTurns: Int { (turns % 4 + 4) % 4 }
}

enum PaperSize: String, CaseIterable, Codable { case original, a4, letter }
extension PaperSize {
    func placement(of size:CGSize,margin:CGFloat) throws -> (paper:CGRect,image:CGRect,scale:CGFloat) {
        let portrait:CGSize
        switch self {
        case .original:
            // A PDF viewer's page-size limit is in points, not image pixels.
            let factor = min(1,(14_400-2*margin)/max(size.width,size.height))
            portrait = CGSize(width:min(14_400,size.width*factor+2*margin),
                              height:min(14_400,size.height*factor+2*margin))
        case .a4: portrait = LayoutPaper.a4.size
        case .letter: portrait = LayoutPaper.letter.size
        }
        let target = self != .original && size.width > size.height
            ? CGSize(width:portrait.height,height:portrait.width) : portrait
        guard margin.isFinite, margin >= 0, min(target.width,target.height) > 2*margin,
              max(target.width,target.height) <= 14_400,
              size.width.isFinite, size.height.isFinite, min(size.width,size.height) > 0 else {
            throw DeskError("页边距与纸张尺寸不匹配，请减小边距。")
        }
        let scale = min((target.width-2*margin)/size.width,(target.height-2*margin)/size.height)
        let image = CGRect(x:(target.width-size.width*scale)/2,y:(target.height-size.height*scale)/2,
                           width:size.width*scale,height:size.height*scale)
        return (.init(origin:.zero,size:target),image,scale)
    }
}
enum JoinMode: String, CaseIterable, Codable { case separate, vertical, horizontal }

enum PDFEngine {
    private struct Failure: LocalizedError {
        let message: String
        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }

    private static let unit = CGRect(x: 0, y: 0, width: 1, height: 1)
    private static let maxEdge: CGFloat = 14_400

    static func load(_ url: URL) throws -> [Sheet] {
        if Sheet(source: url).isPDF {
            let document = try openPDF(url)
            var pages = (0..<document.pageCount).map { Sheet(source:url,index:$0) }
            try BookmarkReader.read(document,into:&pages)
            return pages
        }
        if url.pathExtension.lowercased() == "svg" {
            var page = Sheet(source:url)
            page.svgSize = try SVGImage(url).size
            return [page]
        }
        let source = try openImage(url)
        try ImageIntegrity.check(url,source:source)
        if CGImageSourceGetType(source) as String? == UTType.tiff.identifier {
            return (0..<CGImageSourceGetCount(source)).map { Sheet(source: url, index: $0) }
        }
        return [Sheet(source: url, index: CGImageSourceGetPrimaryImageIndex(source))]
    }

    static func preview(_ sheet: Sheet, maxPixels: Int) throws -> NSImage {
        try preview(sheet,maxPixels:maxPixels,files:Documents())
    }

    static func preview(_ sheet:Sheet, maxPixels:Int, files input:Documents) throws -> NSImage {
        let limit = max(1, min(8192, maxPixels))
        if sheet.isPDF {
            defer { withExtendedLifetime(input) {} }
            let page = try input.page(for: sheet)
            return try bitmap(size: visibleSize(page), limit: limit) { context in
                page.draw(with: .cropBox, to: context)
                sheet.drawNotes(context, in: CGRect(origin: .zero, size: visibleSize(page)))
            }
        }
        let picture = try Picture(sheet, limit: limit)
        return try bitmap(size: picture.size, limit: limit) { context in
            picture.draw(in: context)
            sheet.drawNotes(context, in: CGRect(origin: .zero, size: picture.size))
        }
    }

    /// Render straight to the requested pixel grid. A fresh bitmap drops
    /// original metadata, respects EXIF and can preserve transparent pixels.
    static func raster(_ sheet: Sheet, size: CGSize, fill: Bool, alpha: Bool) throws -> CGImage {
        guard size.width.isFinite, size.height.isFinite, min(size.width, size.height) >= 1,
              max(size.width,size.height) <= 12000, size.width * size.height <= 54_000_000 else {
            throw DeskError("图片过大，请减小尺寸。")
        }
        let flags = (alpha ? CGImageAlphaInfo.premultipliedLast : .noneSkipLast).rawValue
        guard let ctx = CGContext(data:nil, width:Int(size.width), height:Int(size.height), bitsPerComponent:8,
                                  bytesPerRow:0, space:CGColorSpace(name:CGColorSpace.sRGB)!, bitmapInfo:flags)
        else { throw DeskError("无法为图像分配空间。") }
        let bounds = CGRect(origin:.zero,size:size)
        if alpha && !sheet.isPDF { ctx.clear(bounds) }
        else { ctx.setFillColor(CGColor(gray:1,alpha:1)); ctx.fill(bounds) }
        let natural = try dimensions(sheet)
        let scale = fill ? max(size.width/natural.width,size.height/natural.height) :
            min(size.width/natural.width,size.height/natural.height)
        guard scale.isFinite && scale > 0 else { throw DeskError("图片尺寸无效。") }
        let w = natural.width*scale, h = natural.height*scale
        ctx.translateBy(x:(size.width-w)/2, y:(size.height-h)/2)
        ctx.interpolationQuality = .high
        if sheet.isPDF {
            // PDFPage holds its owning document weakly. Keep it alive until
            // PDFKit has finished drawing (also under whole-module -O).
            let files = Documents()
            defer { withExtendedLifetime(files) {} }
            let page = try files.page(for:sheet)
            ctx.scaleBy(x:scale,y:scale)
            page.draw(with:.cropBox,to:ctx)
            sheet.drawNotes(ctx,in:CGRect(origin:.zero,size:natural))
        } else {
            let image = try Picture(sheet, limit:Int(min(12000,ceil(max(w,h)))))
            ctx.scaleBy(x:w/image.size.width, y:h/image.size.height)
            image.draw(in:ctx)
            sheet.drawNotes(ctx,in:CGRect(origin:.zero,size:image.size))
        }
        guard let output = ctx.makeImage() else { throw DeskError("图片渲染失败。") }
        return output
    }

    static func export(_ sheets: [Sheet], to url: URL, paper: PaperSize, margin: CGFloat,
                       join: JoinMode, gap: CGFloat, visibleOnly:Bool = false) throws {
        guard !sheets.isEmpty else { throw Failure("请先添加要导出的页面。") }
        let files = FileManager.default
        guard url.isFileURL, !files.fileExists(atPath: url.path) else {
            throw Failure("输出文件已存在或位置不可用，请另选文件名。")
        }
        let temp = url.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).pdf")
        defer { try? files.removeItem(at: temp) }

        if join != .separate {
            let scratch = try Scratch()
            defer { scratch.clean() }
            let master = scratch.url("pages.pdf")
            try export(sheets, to: master, paper: paper, margin: margin, join: .separate, gap: 0,
                       visibleOnly:visibleOnly)
            guard let document = PDFDocument(url: master) else { throw writeError }
            try joinPages(document, from: master, to: temp, vertical: join == .vertical, gap: gap)
        } else if visibleOnly {
            try NoteExport.rasterize(sheets,to:temp,paper:paper,margin:margin)
        } else if sheets.contains(where: { !$0.notes.isEmpty }) {
            try NoteExport.write(sheets, to: temp, paper: paper, margin: margin)
        } else if sheets.allSatisfy({ !$0.isPDF }) {
            // Stream photos directly to avoid retaining a batch of full-size images.
            guard let pdf = CGContext(temp as CFURL, mediaBox: nil, nil) else { throw writeError }
            defer { pdf.closePDF() }
            for sheet in sheets {
                try Task.checkCancellation()
                try autoreleasepool {
                    try Picture(sheet).append(to: pdf, paper: paper, margin: margin)
                }
            }
        } else {
            let scratch = try Scratch()
            defer { scratch.clean() }
            let pictures = sheets.filter { !$0.isPDF }
            let photos = scratch.url("photos.pdf")
            if !pictures.isEmpty {
                try export(pictures, to: photos, paper: paper, margin: margin, join: .separate, gap: 0)
            }
            var photo = 0
            let files = Documents()
            var inputs = [Sheet](), boxes = [String]()
            var counts = [URL: Int]()
            for (index, sheet) in sheets.enumerated() {
                try Task.checkCancellation()
                if !sheet.isPDF {
                    inputs.append(Sheet(source: photos, index: photo))
                    photo += 1
                    continue
                }
                let count = try counts[sheet.source] ?? openPDF(sheet.source).pageCount
                guard sheet.index >= 0 && sheet.index < count else { throw Failure("源文件页码已变更，请重新导入。") }
                counts[sheet.source] = count
                if sheet.hasCrop {
                    let box = try files.page(for: sheet).bounds(for: .cropBox)
                    boxes.append("\(index) \(box.minX) \(box.minY) \(box.maxX) \(box.maxY)")
                }
                inputs.append(sheet)
            }
            let uncut = boxes.isEmpty ? temp : scratch.url("uncut.pdf")
            try LocalPDF.assemble(inputs, to: uncut)
            if !boxes.isEmpty {
                let plan = scratch.url("boxes.txt")
                try (boxes.joined(separator: "\n") + "\n").write(to: plan, atomically: true, encoding: .utf8)
                try LocalPDF.run(["boxes", uncut.path, plan.path, temp.path], helper:.composer)
            }
        }
        let count = join == .separate ? sheets.count : 1
        guard let result = CGPDFDocument(temp as CFURL), result.numberOfPages == count,
              result.page(at: count) != nil else { throw writeError }
        try files.moveItem(at: temp, to: url)
    }

    private static var writeError: Failure {
        Failure("无法写入完整的 PDF，请检查可用空间和文件夹权限。")
    }

    static func openPDF(_ url: URL) throws -> PDFDocument {
        guard let pdf = PDFDocument(url: url) else {
            throw Failure("无法读取「\(url.lastPathComponent)」，请确认 PDF 完整且可访问。")
        }
        guard !pdf.isLocked else { throw Failure("「\(url.lastPathComponent)」已加密，请先提供解锁后的 PDF。") }
        guard pdf.allowsCopying, pdf.allowsDocumentAssembly, pdf.allowsDocumentChanges else {
            throw Failure("「\(url.lastPathComponent)」限制了复制或编辑，请使用有编辑权限的 PDF。")
        }
        guard pdf.pageCount > 0 else { throw Failure("「\(url.lastPathComponent)」没有可用页面。") }
        return pdf
    }

    private static func openImage(_ url: URL) throws -> CGImageSource {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let name = CGImageSourceGetType(source) as String?,
              UTType(name)?.conforms(to: .image) == true, CGImageSourceGetCount(source) > 0 else {
            throw Failure("无法识别「\(url.lastPathComponent)」，请检查文件或换用 JPG、PNG、HEIC 等图片。")
        }
        return source
    }

    private static func validCrop(_ sheet: Sheet) throws -> CGRect {
        let rect = unit.intersection(sheet.crop)
        guard !rect.isEmpty, rect.width.isFinite, rect.height.isFinite else {
            throw Failure("裁剪区域无效，请重新框选。")
        }
        return rect
    }

    static func visibleSize(_ page: PDFPage) -> CGSize {
        page.bounds(for: .cropBox).applying(page.transform(for: .cropBox)).size
    }

    // One cache per export. Each page is copied so reusing the same source twice
    // never carries changes from one copy into the other.
    final class Documents {
        private var opened: [URL: PDFDocument] = [:]
        private var uses = 0

        // Page trees can be expensive to reopen per page. PDFKit can also
        // retain every page it touches, so cap the lifetime of a batch.
        func document(for sheet:Sheet) throws -> PDFDocument {
            guard sheet.isPDF else { throw Failure("请提供 PDF 页面。") }
            if uses >= 64 || (opened.count >= 4 && opened[sheet.source] == nil) {
                opened.removeAll(keepingCapacity:true)
                uses = 0
            }
            uses += 1
            if let existing = opened[sheet.source] { return existing }
            let file = try openPDF(sheet.source)
            opened[sheet.source] = file
            return file
        }
        func page(for sheet: Sheet) throws -> PDFPage {
            let document = try document(for:sheet)
            guard sheet.index >= 0, sheet.index < document.pageCount,
                  let page = document.page(at: sheet.index)?.copy() as? PDFPage else {
                throw Failure("无法读取「\(sheet.source.lastPathComponent)」的指定页面，文件可能已更改。")
            }
            page.rotation = (page.rotation + 90 * sheet.quarterTurns) % 360
            let size = visibleSize(page)
            guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 else {
                throw Failure("「\(sheet.source.lastPathComponent)」的页面尺寸无效。")
            }
            let crop = try validCrop(sheet)
            if crop != unit {
                // PDFKit's transform includes native /Rotate and a nonzero CropBox origin.
                let visible = CGRect(x: crop.minX * size.width, y: (1 - crop.maxY) * size.height,
                                     width: crop.width * size.width, height: crop.height * size.height)
                let box = visible.applying(page.transform(for: .cropBox).inverted())
                page.setBounds(box, for: .cropBox)
            }
            return page
        }
    }

    private static func bitmap(size: CGSize, limit: Int, draw: (CGContext) -> Void) throws -> NSImage {
        let scale = CGFloat(limit) / max(size.width, size.height)
        let width = max(1, (size.width * scale).rounded())
        let height = max(1, (size.height * scale).rounded())
        guard width.isFinite, height.isFinite, width <= 8192, height <= 8192,
              let context = CGContext(data: nil, width: Int(width), height: Int(height), bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw Failure("无法生成预览，请尝试缩小图片或页面。")
        }
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.scaleBy(x: width / size.width, y: height / size.height)
        context.interpolationQuality = .high
        draw(context)
        guard let image = context.makeImage() else { throw Failure("无法生成预览。") }
        return NSImage(cgImage: image, size: CGSize(width: width, height: height))
    }

    private struct Picture {
        private enum Artwork {
            case bitmap(CGImage)
            case svg(SVGImage)
            var size: CGSize {
                switch self {
                case .bitmap(let image): return CGSize(width:image.width,height:image.height)
                case .svg(let image): return image.size
                }
            }
            func draw(in context: CGContext) {
                switch self {
                case .bitmap(let image): context.draw(image,in:CGRect(origin:.zero,size:size))
                case .svg(let image): image.draw(in:context)
                }
            }
        }
        private let artwork: Artwork
        let turns: Int
        let window: CGRect
        var size: CGSize { window.size }

        static func exportEdge(_ width:Int,_ height:Int) -> Int {
            // Keep the full resolution of tall screenshots and panorama scans
            // while bounding the amount decoded for oversized sources.
            let edge = max(width,height)
            if min(width,height) > 0, edge <= 100_000, width*height <= 54_000_000 { return edge }
            return 12_000
        }

        // Keep JPEG coefficients intact instead of storing decoded photo pixels
        // as a much larger Flate stream. Replace EXIF/IPTC/XMP before embedding.
        private static func compressedJPEG(_ source: CGImageSource) -> (CGImage, Int)? {
            guard CGImageSourceGetType(source) as String? == UTType.jpeg.identifier,
                  let metadata = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let w = metadata[kCGImagePropertyPixelWidth] as? Int,
                  let h = metadata[kCGImagePropertyPixelHeight] as? Int, max(w, h) <= Self.exportEdge(w,h),
                  let rotation = [1: 0, 6: 1, 3: 2, 8: 3][metadata[kCGImagePropertyOrientation] as? Int ?? 1]
            else { return nil }
            let data = NSMutableData()
            let options: [CFString: Any] = [
                kCGImageDestinationMetadata: CGImageMetadataCreateMutable(),
                kCGImageMetadataShouldExcludeGPS: true,
                kCGImageMetadataShouldExcludeXMP: true
            ]
            guard let target = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil),
                  CGImageDestinationCopyImageSource(target, source, options as CFDictionary, nil),
                  let clean = CGImageSourceCreateWithData(data, nil),
                  let image = CGImageSourceCreateImageAtIndex(clean, 0, nil) else { return nil }
            return (image, rotation)
        }

        init(_ sheet: Sheet, limit: Int? = nil) throws {
            let crop = try validCrop(sheet)
            if sheet.isSVG {
                artwork = .svg(try SVGImage(sheet.source))
                turns = sheet.quarterTurns
            } else {
                let source = try openImage(sheet.source)
                if limit == nil, sheet.index == 0, let (cg, exif) = Self.compressedJPEG(source) {
                    artwork = .bitmap(cg)
                    turns = (sheet.quarterTurns + exif) % 4
                } else {
                    let maxPixels: Int
                    if let limit {
                        maxPixels = Int(ceil(min(12_000,CGFloat(limit)/max(crop.width,crop.height))))
                    } else if let metadata = CGImageSourceCopyPropertiesAtIndex(source,sheet.index,nil) as? [CFString:Any],
                              let w = metadata[kCGImagePropertyPixelWidth] as? Int,
                              let h = metadata[kCGImagePropertyPixelHeight] as? Int {
                        maxPixels = Self.exportEdge(w,h)
                    } else { maxPixels = 12_000 }
                    let options: [CFString: Any] = [
                        kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceCreateThumbnailWithTransform: true,
                        kCGImageSourceThumbnailMaxPixelSize: maxPixels
                    ]
                    guard sheet.index >= 0, sheet.index < CGImageSourceGetCount(source),
                          let cg = CGImageSourceCreateThumbnailAtIndex(source, sheet.index, options as CFDictionary) else {
                        throw Failure("无法解码「\(sheet.source.lastPathComponent)」，请检查图片是否损坏。")
                    }
                    artwork = .bitmap(cg)
                    turns = sheet.quarterTurns
                }
            }
            let width = turns % 2 == 0 ? artwork.size.width : artwork.size.height
            let height = turns % 2 == 0 ? artwork.size.height : artwork.size.width
            window = CGRect(x: crop.minX * width, y: (1 - crop.maxY) * height,
                            width: crop.width * width, height: crop.height * height)
        }

        func draw(in context: CGContext) {
            context.saveGState()
            defer { context.restoreGState() }
            context.clip(to: CGRect(origin: .zero, size: size))
            context.translateBy(x: -window.minX, y: -window.minY)
            let width = artwork.size.width, height = artwork.size.height
            switch turns {
            case 1: context.translateBy(x: 0, y: width)
            case 2: context.translateBy(x: width, y: height)
            case 3: context.translateBy(x: height, y: 0)
            default: break
            }
            context.rotate(by: -CGFloat(turns) * .pi / 2)
            artwork.draw(in:context)
        }

        func append(to pdf: CGContext, paper: PaperSize, margin: CGFloat) throws {
            let placement = try paper.placement(of:size,margin:margin)
            var bounds = placement.paper
            let data = Data(bytes: &bounds, count: MemoryLayout<CGRect>.size)
            pdf.beginPDFPage([kCGPDFContextMediaBox: data] as CFDictionary)
            pdf.setFillColor(CGColor(gray: 1, alpha: 1))
            pdf.fill(bounds)
            pdf.translateBy(x:placement.image.minX,y:placement.image.minY)
            pdf.scaleBy(x:placement.scale,y:placement.scale)
            draw(in: pdf)
            pdf.endPDFPage()
        }
    }

    private static func joinPages(_ input: PDFDocument, from source: URL, to url: URL, vertical: Bool, gap: CGFloat) throws {
        let pages = (0..<input.pageCount).compactMap { input.page(at: $0) }
        guard pages.count == input.pageCount, gap.isFinite, gap >= 0 else { throw writeError }
        let sizes = pages.map(visibleSize)
        let cross = sizes.map { vertical ? $0.width : $0.height }
        let ratios = sizes.map { vertical ? $0.height / $0.width : $0.width / $0.height }
        let totalGaps = gap * CGFloat(pages.count - 1)
        let ratioSum = ratios.reduce(0, +)
        // Stay inside the common PDF page-size limit (200 inches), keeping gaps in points.
        let breadth = min(cross.max() ?? 0, maxEdge, (maxEdge - totalGaps) / ratioSum)
        let length = breadth * ratioSum + totalGaps
        guard breadth >= 1, length.isFinite, length >= 1 else {
            throw Failure("拼接后的页面过长，请减少页数或缩小间距。")
        }
        var joined = PhysicalSide(size: CGSize(width: vertical ? breadth : length, height: vertical ? length : breadth))
        var offset: CGFloat = 0
        for i in pages.indices {
            let span = breadth * ratios[i]
            joined.add(i, at: CGRect(x: vertical ? 0 : offset, y: vertical ? length - offset - span : 0,
                                     width: vertical ? breadth : span, height: vertical ? span : breadth))
            offset += span + gap
        }
        try PhysicalSide.write([joined], from: source, to: url)
    }
}

extension PDFEngine {
    static func dimensions(_ sheet: Sheet) throws -> CGSize {
        if sheet.isPDF {
            let files = Documents()
            defer { withExtendedLifetime(files) {} }
            return try visibleSize(files.page(for: sheet))
        }
        if sheet.isSVG {
            let size = try sheet.svgSize ?? SVGImage(sheet.source).size
            let swap = sheet.quarterTurns % 2 == 1
            let crop = try validCrop(sheet)
            return CGSize(width:(swap ? size.height : size.width)*crop.width,
                          height:(swap ? size.width : size.height)*crop.height)
        }
        let source = try openImage(sheet.source)
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, sheet.index, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0 else { throw Failure("图片尺寸无效。") }
        let rotated = (properties[kCGImagePropertyOrientation] as? Int ?? 1) >= 5
        let swap = rotated != (sheet.quarterTurns % 2 == 1)
        let crop = try validCrop(sheet)
        return CGSize(width: CGFloat(swap ? height : width) * crop.width, height: CGFloat(swap ? width : height) * crop.height)
    }
    static func select(_ mode: PageFilter, from sheets: [Sheet]) throws -> [Int] {
        let files = Documents()
        if mode == .duplicate { return try duplicates(in:sheets,files:files) }
        var values = [Int]()
        for (i, sheet) in sheets.enumerated() {
            try Task.checkCancellation()
            let matches = try autoreleasepool {
                let page = sheet.isPDF ? try files.page(for: sheet) : nil
                if mode == .blank {
                    if let page, !page.annotations.isEmpty || !(page.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return false }
                    let proof = try preview(sheet, maxPixels: 1200, files:files)
                    guard let image = proof.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return false }
                    var bytes = [UInt8](repeating: 0, count: image.width * image.height)
                    bytes.withUnsafeMutableBytes { data in
                        guard let ctx = CGContext(data: data.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                                                  bytesPerRow: image.width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0) else { return }
                        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
                    }
                    return !bytes.contains { $0 < 250 }
                }
                let size = try page.map { visibleSize($0) } ?? dimensions(sheet)
                return mode == .landscape ? size.width > size.height : size.width <= size.height
            }
            if matches { values.append(i) }
        }
        return values
    }

    /// Only suggest later copies. A small render partitions candidates, but a
    /// match requires exact pixels at a second scale. Retain just one large proof.
    private static func duplicates(in sheets:[Sheet], files:Documents) throws -> [Int] {
        struct Key:Hashable {
            let width:CGFloat, height:CGFloat
            let pixels:Int, text:Int, correction:Int?, title:Int?
        }
        func pixels(_ index:Int, _ limit:Int) throws -> Data {
            try Task.checkCancellation()
            let proof = try preview(sheets[index],maxPixels:limit,files:files)
            guard let cg = proof.cgImage(forProposedRect:nil,context:nil,hints:nil),
                  let content = cg.dataProvider?.data else { throw DeskError("无法比对第 \(index+1) 页。") }
            return content as Data
        }
        var seen = [Key:Int](), alternatives = [Key:[Int:Int]]()
        var retained:(index:Int, data:Data)?
        var matches = [Int]()
        for (i,sheet) in sheets.enumerated() {
            try Task.checkCancellation()
            try autoreleasepool {
                let page = sheet.isPDF ? try files.page(for:sheet) : nil
                let size = try page.map(visibleSize) ?? dimensions(sheet)
                let key = Key(width:size.width,height:size.height,pixels:try pixels(i,192).hashValue,
                              text:(page?.string ?? "").hashValue,correction:sheet.correction?.hashValue,
                              title:sheet.bookmarks.isEmpty ? nil:sheet.bookmarks.map(\.title).hashValue)
                guard let earlier = seen[key] else { seen[key] = i; return }
                let high = try pixels(i,1440)
                let fingerprint = high.hashValue
                let ref = alternatives[key]?[fingerprint] ?? earlier
                if retained?.index != ref { retained = (ref,try pixels(ref,1440)) }
                if retained?.data == high { matches.append(i) }
                else { alternatives[key,default:[:]][fingerprint] = i }
            }
        }
        return matches
    }
}
