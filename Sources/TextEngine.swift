import AppKit
import CoreText
import PDFKit
import Vision

enum TextEngine {
    private struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    private static let empty = Failure("没有找到可识别的文字，请检查裁剪范围、页面方向和清晰度。")
    private static let invalid = Failure("页面无法读取，请检查原文件和编辑权限。")
    private static let writeFailure = Failure("无法保存结果，请确认保存位置可用，且文件名未被占用。")
    private static let full = CGRect(x: 0, y: 0, width: 1, height: 1)

    // Positions are in points in the visible page, starting at the lower left.
    struct Fragment {
        let value: String
        let rect: CGRect
    }

    private struct Content {
        let size: CGSize
        let fragments: [Fragment]
        var native = false
        var extra: [Fragment] = []
        var image: CGImage?
    }

    /// PDFKit sometimes glues CJK words across an entire form row. It divides
    /// the empty space equally between the two adjoining character selections.
    /// Split only where two oversized, consecutive glyphs confirm such a gap.
    private static func fields(_ value: String, page: PDFPage, range: NSRange,
                               frame: CGRect, transform: CGAffineTransform, reading: CGAffineTransform) -> [Fragment] {
        let original = [Fragment(value: value, rect: frame)]
        let upright = frame.applying(reading)
        let n = range.length
        guard (2...256).contains(n), upright.width > upright.height * CGFloat(n) * 0.80,
              value.unicodeScalars.allSatisfy({ (0x3400...0x9fff).contains($0.value) }) else { return original }
        var glyphs = [CGRect]()
        for i in 0..<n {
            let letter = NSRange(location: range.location + i, length: 1)
            guard let bounds = page.selection(for: letter)?.bounds(for: page), !bounds.isEmpty else { return original }
            glyphs.append(bounds.applying(transform).applying(reading))
        }
        let nominal = min(max(glyphs.map(\.width).min() ?? 0, upright.height*0.65), upright.height)
        let threshold = max(upright.height * 1.35, nominal * 1.65)
        var output: [Fragment] = []
        var start = 0, left = upright.minX
        let text = value as NSString
        func append(_ end: Int, _ right: CGFloat) {
            guard end > start, right > left else { return }
            let rect = CGRect(x: left, y: upright.minY, width: right - left, height: upright.height)
            output.append(Fragment(value: text.substring(with: NSRange(location: start, length: end-start)),
                                   rect: rect.applying(reading.inverted())))
        }
        for i in 1..<n {
            let a = glyphs[i-1], b = glyphs[i]
            guard a.width > threshold && b.width > threshold && a.midX < b.midX else { continue }
            let right = left + CGFloat(i-start) * nominal
            let next = a.maxX * 2 - right
            guard next > right + nominal, next < upright.maxX else { continue }
            append(i, right)
            left = next
            start = i
        }
        guard start > 0 else { return original }
        append(n, upright.maxX)
        return output
    }

    private static func read(_ sheet: Sheet, searchable: Bool = false, forceOCR: Bool = false,
                             files:PDFEngine.Documents) throws -> Content {
        try Task.checkCancellation()
        var size: CGSize?
        var intactScan = false
        if sheet.notes.isEmpty && sheet.source.pathExtension.lowercased() == "pdf" {
            let document = try files.document(for:sheet)
            defer { withExtendedLifetime(document) {} }
            guard sheet.index >= 0, sheet.index < document.pageCount,
                  let page = document.page(at: sheet.index) else { throw invalid }
            let original = page.rotation
            defer { if page.rotation != original { page.rotation = original } }
            if !sheet.turns.isMultiple(of:4) { page.rotation = (original + ((sheet.turns % 4 + 4) % 4) * 90) % 360 }
            let transform = page.transform(for: .cropBox)
            let bounds = page.bounds(for: .cropBox)
            let visible = bounds.applying(transform).size
            let crop = full.intersection(sheet.crop)
            guard !crop.isEmpty else { throw invalid }
            let area = CGRect(x: crop.minX * visible.width, y: (1 - crop.maxY) * visible.height,
                              width: crop.width * visible.width, height: crop.height * visible.height)
            size = area.size
            let uncropped = crop == full && page.bounds(for: .mediaBox) == bounds
            intactScan = searchable && !forceOCR && uncropped && (page.string ?? "").isEmpty
            if !forceOCR, let source = page.string, !source.isEmpty {
                let string = ChineseText.readable(source) as NSString
                let words = try NSRegularExpression(pattern: #"\S+"#)
                var fragments = [Fragment]()
                var clipped = false
                // Normalize the reading order when the user rotates a native text page.
                let reading = CGAffineTransform(rotationAngle: CGFloat(sheet.turns % 4) * .pi / 2)
                for match in words.matches(in: source, range: NSRange(location: 0, length: string.length)) {
                    guard let selection = page.selection(for: match.range) else { continue }
                    let rect = selection.bounds(for: page).applying(transform)
                    guard !rect.isEmpty, area.intersects(rect) else { continue }
                    let parts = fields(string.substring(with: match.range), page: page, range: match.range,
                                       frame: rect, transform: transform, reading: reading)
                    for part in parts where area.intersects(part.rect) {
                        if !uncropped && !area.contains(part.rect) { clipped = true; continue }
                        let contributing = part.rect.offsetBy(dx: -area.minX, dy: -area.minY)
                        fragments.append(Fragment(value: part.value, rect: contributing))
                    }
                }
                if !fragments.isEmpty && !clipped {
                    var additions: [Fragment] = []
                    if source.utf16.count < 500 && PDFImages.hasScan(page.pageRef) {
                        let recognized = try recognize(render(sheet), size: area.size)
                        additions = recognized.filter { item in
                            !fragments.contains { existing in
                                let overlap = existing.rect.intersection(item.rect)
                                return !overlap.isEmpty &&
                                    overlap.height >= min(item.rect.height, existing.rect.height) * 0.5 &&
                                    overlap.width >= min(item.rect.width, existing.rect.width) * 0.45
                            }
                        }
                        fragments.append(contentsOf: additions)
                    }
                    if !searchable {
                        return Content(size: area.size, fragments: fragments.map { Fragment(value: $0.value, rect: $0.rect.applying(reading)) })
                    }
                    // Never copy the original content stream when it contains hidden margins.
                    if uncropped {
                        return Content(size: area.size, fragments: fragments, native: true, extra: additions)
                    }
                    return Content(size: area.size, fragments: fragments, image: try render(sheet))
                }
            }
        }
        let image = try render(sheet)
        // A raster is measured in pixels. Reusing those dimensions as points
        // would enlarge annotated PDFs and alter their physical print size.
        let canvas:CGSize
        if let size { canvas = size }
        else if searchable {
            let visible = try PDFEngine.dimensions(sheet)
            let ratio = min(1,14_400 / max(visible.width,visible.height))
            canvas = CGSize(width:visible.width*ratio,height:visible.height*ratio)
        } else { canvas = CGSize(width:image.width,height:image.height) }
        let fragments = try recognize(image, size: canvas)
        if intactScan { return Content(size: canvas, fragments: fragments, native: true, extra: fragments) }
        return Content(size: canvas, fragments: fragments, image: image)
    }

    private static func recognize(_ image: CGImage, size canvas: CGSize, english: Bool = false) throws -> [Fragment] {
        // Recognize tall scans in bands so the OCR model sees full-sized glyphs.
        // Move each cut to a clear line and map the local boxes back to the page.
        var fragments = [Fragment]()
        for band in bands(image) {
            try Task.checkCancellation()
            guard let tile = image.cropping(to: band) else { throw invalid }
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.recognitionLanguages = english ? ["en-US"] : ["zh-Hans", "en-US", "zh-Hant"]
            request.usesLanguageCorrection = true
            do {
                try VNImageRequestHandler(cgImage: tile, options: [:]).perform([request])
            } catch {
                throw Failure("本机文字识别失败，请检查页面方向或图片质量。\(error.localizedDescription)")
            }
            for item in request.results ?? [] {
                guard let raw = item.topCandidates(1).first?.string.trimmingCharacters(in: .whitespacesAndNewlines),
                      !raw.isEmpty else { continue }
                let text = ChineseText.readable(raw)
                let rect = item.boundingBox.applying(CGAffineTransform(scaleX: band.width, y: band.height))
                    .offsetBy(dx: 0, dy: CGFloat(image.height) - band.maxY)
                    .applying(CGAffineTransform(scaleX: canvas.width / CGFloat(image.width), y: canvas.height / CGFloat(image.height)))
                fragments.append(Fragment(value: text, rect: rect))
            }
        }
        return fragments
    }

    private static func bands(_ image: CGImage) -> [CGRect] {
        let w = image.width, h = image.height
        let whole = CGRect(x: 0, y: 0, width: w, height: h)
        guard h > 2*w, h > 2000 else { return [whole] }
        let probeWidth = 300
        var samples = [UInt8](repeating: 255, count: probeWidth*h)
        samples.withUnsafeMutableBytes { buffer in
            guard let c = CGContext(data: buffer.baseAddress, width: probeWidth, height: h, bitsPerComponent: 8,
                                    bytesPerRow: probeWidth, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0) else { return }
            c.draw(image, in: CGRect(x: 0, y: 0, width: probeWidth, height: h))
        }
        let n = min(12, max(2, Int((Double(h) / Double(w) / 1.4).rounded())))
        var start = 0, output = [CGRect]()
        for i in 1..<n {
            let center = h*i/n
            let limit = min(h/n/4, 300)
            var score = Int.max, cut = center
            for y in (center-limit)...(center+limit) {
                var ink = 0
                for x in 0..<probeWidth where samples[y*probeWidth+x] < 220 { ink += 1 }
                let value = ink*500 + abs(y-center)
                if value < score { cut = y; score = value }
            }
            output.append(CGRect(x: 0, y: start, width: w, height: cut-start))
            start = cut
        }
        output.append(CGRect(x: 0, y: start, width: w, height: h-start))
        return output
    }

    private static func render(_ sheet: Sheet) throws -> CGImage {
        var preview = try PDFEngine.preview(sheet, maxPixels: 2700)
        if preview.size.height > preview.size.width * 2 {
            preview = try PDFEngine.preview(sheet, maxPixels: 5400)
        }
        guard let image = preview.cgImage(forProposedRect: nil, context: nil, hints: nil) else { throw invalid }
        return image
    }

    static func lines(_ fragments: [Fragment]) -> [[Fragment]] {
        var lines = [[Fragment]]()
        for item in fragments.sorted(by: { $0.rect.midY > $1.rect.midY }) {
            if let first = lines.last?.first,
               abs(first.rect.midY - item.rect.midY) < max(first.rect.height, item.rect.height) * 0.45 {
                lines[lines.count - 1].append(item)
            } else {
                lines.append([item])
            }
        }
        return lines.map { line in
            var cells = [Fragment]()
            var previous: CGRect?
            for item in line.sorted(by: { $0.rect.minX < $1.rect.minX }) {
                if let prior = previous, item.rect.minX - prior.maxX < 0.75 * min(prior.height, item.rect.height) {
                    let cell = cells.removeLast()
                    cells.append(Fragment(value: cell.value + " " + item.value, rect: cell.rect.union(item.rect)))
                } else {
                    cells.append(item)
                }
                previous = item.rect
            }
            return cells
        }
    }

    // A missing value should leave a blank cell, never shift a price into a quantity
    // column. Match nearby wider rows by common left, right or centre alignment.
    private static func arrange(_ fragments: [Fragment]) -> [[String]] {
        let rows = lines(fragments)
        func fit(_ row: [Fragment], in reference: [Fragment]) -> [String]? {
            guard row.count < reference.count, reference.count <= 128 else { return nil }
            var result = [String](repeating: "", count: reference.count)
            var next = 0
            for cell in row {
                let a = cell.rect
                var candidate: Int?, score: CGFloat = 1.15
                for index in next..<reference.count {
                    let b = reference[index].rect
                    let span = max(a.height, b.height)
                    if b.minX > a.maxX + span { break }
                    let d = min(abs(a.minX - b.minX), abs(a.maxX - b.maxX), abs(a.midX - b.midX)) / span
                    if d < score { candidate = index; score = d }
                }
                guard let index = candidate else { return nil }
                result[index] = cell.value
                next = index + 1
            }
            return result
        }
        return rows.enumerated().map { i, cells in
            var best = cells.map(\.value)
            guard !cells.isEmpty, cells.count < 128 else { return best }
            for direction in [-1, 1] {
                for step in 1...5 {
                    let j = i + direction * step
                    guard rows.indices.contains(j), let a = rows[j].first?.rect,
                          let b = rows[j - direction].first?.rect,
                          abs(a.midY - b.midY) < min(a.height, b.height) * 3.35,
                          max(a.height, b.height) < min(a.height, b.height) * 1.45 else { break }
                    if best.count >= rows[j].count { continue }
                    if cells.count == 1 {
                        // Only pad a one-cell line inside a table, not a heading or a footnote.
                        guard i > 0, i+1 < rows.count, rows[i-1].count >= 2, rows[i+1].count >= 2 else { break }
                    }
                    if let padded = fit(cells, in: rows[j]) { best = padded }
                    else { break }
                }
            }
            return best
        }
    }

    static func correctedRows(_ corrected:String) -> [[String]] {
        corrected.replacingOccurrences(of: "\r\n", with: "\n")
                .replacingOccurrences(of: "\r", with: "\n")
                .components(separatedBy: "\n").map { $0.components(separatedBy: "\t") }
    }

    static func rows(_ page: Sheet, forceOCR: Bool = false,files:PDFEngine.Documents = .init()) throws -> [[String]] {
        try Task.checkCancellation()
        if let corrected = page.correction { return correctedRows(corrected) }
        return try autoreleasepool { arrange(try read(page, forceOCR: forceOCR,files:files).fragments) }
    }

    struct Box {
        let text: String
        let rect: CGRect  // top-left, normalised within the visible page
        let turns: Int
    }
    /// The Latin recognizer and the CJK model make different errors on labels
    /// with mixed letters and digits. Reuse the rendered page for both passes.
    static func matchingLines(_ page: Sheet, needle: String, options: String.CompareOptions) throws -> [CGRect] {
        let image = try render(page)
        let useLatin = needle.unicodeScalars.allSatisfy(\.isASCII) && needle.contains(where:\.isLetter)
        var boxes = [CGRect]()
        for latin in (useLatin ? [false,true] : [false]) {
            let fragments = try recognize(image, size:CGSize(width:1,height:1),english:latin)
            for fragment in fragments where fragment.value.range(of:needle,options:options) != nil {
                let rect = CGRect(x:fragment.rect.minX,y:1-fragment.rect.maxY,
                                  width:fragment.rect.width,height:fragment.rect.height).intersection(full)
                if !rect.isEmpty && !boxes.contains(where:{ $0.intersects(rect) }) { boxes.append(rect) }
            }
        }
        return boxes
    }
    static func boxes(_ page: Sheet, forceOCR: Bool = false,files:PDFEngine.Documents = .init()) throws -> [Box] {
        let content = try read(page, forceOCR: forceOCR,files:files)
        let turns = content.image == nil ? (page.turns % 4 + 4) % 4 : 0
        let transform = CGAffineTransform(rotationAngle: -CGFloat(turns) * .pi / 2)
        let size = content.size
        return lines(content.fragments).flatMap { line in
            line.compactMap { fragment -> Box? in
                let rect = fragment.rect.applying(transform)
                let normalized = CGRect(x: rect.minX / size.width, y: 1 - rect.maxY / size.height,
                                        width: rect.width / size.width, height: rect.height / size.height)
                    .intersection(full)
                guard !normalized.isEmpty else { return nil }
                return Box(text: fragment.value, rect: normalized, turns: turns)
            }
        }
    }

    static func grids(_ pages: [Sheet], forceOCR: Bool = false,
                      progress: (@Sendable (Int, Int) -> Void)? = nil) throws -> [[[String]]] {
        let files = PDFEngine.Documents()
        let results = try pages.enumerated().map { i, sheet in
            if i % max(1, pages.count / 100) == 0 || i + 1 == pages.count {
                progress?(i + 1, pages.count)
            }
            return try rows(sheet, forceOCR: forceOCR, files: files)
        }
        guard results.contains(where: { table in table.contains { row in
            row.contains { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        } }) else { throw empty }
        return results
    }

    static func text(_ pages: [Sheet], forceOCR: Bool = false,
                     progress: (@Sendable (Int, Int) -> Void)? = nil) throws -> String {
        try grids(pages, forceOCR: forceOCR, progress: progress).map { rows in
            rows.map { $0.joined(separator: "\t") }.joined(separator: "\n")
        }.joined(separator: "\n\n")
    }

    // Consecutive aligned rows become real Word table cells, preserving tabular edits.
    private static func paragraph(_ value: String) -> String {
        let cleaned = value.unicodeScalars.filter { $0.value >= 32 && $0.value != 0xFFFE && $0.value != 0xFFFF }
        let text = String(cleaned).replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
        return """
        <w:p><w:pPr><w:spacing w:after="100"/></w:pPr><w:r><w:rPr>
        <w:rFonts w:ascii="Calibri" w:hAnsi="Calibri" w:eastAsia="PingFang SC"/><w:sz w:val="24"/>
        </w:rPr><w:t xml:space="preserve">\(text)</w:t></w:r></w:p>
        """
    }

    private static func wordPage(_ page: [[String]]) -> String {
        var body = ""
        var start = 0
        while start < page.count {
            let columns = page[start].count
            var end = start + 1
            if (2...63).contains(columns) {
                while end < page.count && page[end].count == columns { end += 1 }
            }
            if end == start + 1 {
                body += paragraph(page[start].joined(separator: "    "))
            } else {
                let width = 9360 / columns
                body += #"<w:tbl><w:tblPr><w:tblW w:w="9360" w:type="dxa"/><w:tblBorders>"#
                for edge in ["top", "left", "bottom", "right", "insideH", "insideV"] {
                    body += #"<w:\#(edge) w:val="single" w:sz="4" w:color="B5BED2"/>"#
                }
                body += "</w:tblBorders></w:tblPr><w:tblGrid>"
                body += String(repeating: #"<w:gridCol w:w="\#(width)"/>"#, count: columns) + "</w:tblGrid>"
                for row in page[start..<end] {
                    body += "<w:tr>"
                    for value in row {
                        body += #"<w:tc><w:tcPr><w:tcW w:w="\#(width)" w:type="dxa"/></w:tcPr>"#
                        body += paragraph(value) + "</w:tc>"
                    }
                    body += "</w:tr>"
                }
                body += "</w:tbl>"
            }
            start = end
        }
        return body
    }

    static func docx(_ pages: [Sheet], to url: URL, forceOCR: Bool = false) throws {
        try writeWord(grids(pages,forceOCR:forceOCR),to:url)
    }

    static func writeWord(_ groups:[[[String]]],to url:URL) throws {
        let pageBreak = #"<w:p><w:r><w:br w:type="page"/></w:r></w:p>"#
        let body = try groups.map { rows -> String in
            try Task.checkCancellation()
            return wordPage(rows)
        }.joined(separator:pageBreak)
        try OfficeWriter.package(url,main:"word/document.xml") { pkg in
            try pkg.xml("word/document.xml", """
            <w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body>
            \(body)<w:sectPr><w:pgSz w:w="12240" w:h="15840"/>
            <w:pgMar w:top="1440" w:bottom="1440" w:left="1440" w:right="1440" w:header="720" w:footer="720" w:gutter="0"/>
            </w:sectPr></w:body></w:document>
            """,type:"wordprocessingml.document.main")
        }
    }

    // Drawing mode 3 embeds searchable text without painting over the scan.
    private static func drawLayer(_ fragments: [Fragment], in context: CGContext) {
        let font = CTFontCreateWithName("PingFangSC-Regular" as CFString, 36, nil)
        for item in fragments where !item.rect.isEmpty {
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: item.value, attributes: [.font:font]))
            let ink = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
            guard !ink.isEmpty else { continue }
            context.saveGState()
            context.translateBy(x: item.rect.minX, y: item.rect.minY)
            context.scaleBy(x: item.rect.width / ink.width, y: item.rect.height / ink.height)
            context.textMatrix = .identity
            context.textPosition = CGPoint(x: -ink.minX, y: -ink.minY)
            context.setTextDrawingMode(.invisible)
            CTLineDraw(line, context)
            context.restoreGState()
        }
    }

    static func searchable(_ pages: [Sheet], to url: URL, forceOCR: Bool = false) throws {
        let files = FileManager.default
        guard !files.fileExists(atPath: url.path) else { throw writeFailure }
        let scratch = try Scratch()
        defer { scratch.clean() }
        let flattened = scratch.url("scans.pdf"), layer = scratch.url("ocr.pdf")
        let rawScans = scratch.url("raw-scans.pdf"), rawLayer = scratch.url("raw-ocr.pdf")
        let assembled = scratch.url("base.pdf"), stage = scratch.url("result.pdf")
        var sources = [Sheet](), scanIndex = 0
        let documents = PDFEngine.Documents()
        var foundText = false, overlay = false
        guard let scans = CGContext(rawScans as CFURL, mediaBox: nil, nil),
              let extra = CGContext(rawLayer as CFURL, mediaBox: nil, nil) else { throw writeFailure }
        do {
            defer { scans.closePDF(); extra.closePDF() }
            for page in pages {
                try autoreleasepool {
                    let content = try read(page, searchable: true, forceOCR: forceOCR,files:documents)
                    foundText = foundText || !content.fragments.isEmpty
                    var box = CGRect(origin: .zero, size: content.size)
                    let data = Data(bytes: &box, count: MemoryLayout<CGRect>.size)
                    let info = [kCGPDFContextMediaBox: data] as CFDictionary
                    extra.beginPDFPage(info)
                    defer { extra.endPDFPage() }
                    if content.native {
                        sources.append(page)
                        if !content.extra.isEmpty {
                            drawLayer(content.extra, in: extra)
                            overlay = true
                        }
                    } else {
                        guard let image = content.image else { throw invalid }
                        scans.beginPDFPage(info)
                        scans.draw(image, in: box)
                        drawLayer(content.fragments, in: scans)
                        scans.endPDFPage()
                        sources.append(Sheet(source: flattened, index: scanIndex))
                        scanIndex += 1
                    }
                }
            }
        }
        try Task.checkCancellation()
        guard foundText else { throw empty }
        if scanIndex > 0 { try ChineseText.finish(rawScans,to:flattened) }
        if overlay { try ChineseText.finish(rawLayer,to:layer) }
        // Preserve the original fonts and full-resolution embedded images on
        // native pages. Only edited, cropped or explicitly re-OCRed pages flatten.
        try LocalPDF.assemble(sources, to: overlay ? assembled : stage)
        if overlay { try LocalPDF.run([assembled.path, "--overlay", layer.path, "--", stage.path]) }
        guard let result = PDFDocument(url: stage), result.pageCount == pages.count,
              pages.indices.contains(where: { !(result.page(at: $0)?.string ?? "").isEmpty }) else { throw writeFailure }
        try files.moveItem(at: stage, to: url)
    }
}
