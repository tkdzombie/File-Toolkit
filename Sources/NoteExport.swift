import AppKit
import PDFKit

enum NoteExport {
    static func write(_ pages: [Sheet], to url: URL, paper: PaperSize, margin: CGFloat) throws {
        if pages.contains(where: \.covered) { return try rasterize(pages, to: url,paper:paper,margin:margin) }
        let scratch = try Scratch()
        defer { scratch.clean() }
        let source = scratch.url("pages.pdf")
        let overlay = scratch.url("notes.pdf")
        try PDFEngine.export(pages.map(\.basePage), to: source, paper: paper, margin: margin, join: .separate, gap: 0)
        guard let doc = PDFDocument(url: source), doc.pageCount == pages.count,
              let ctx = CGContext(overlay as CFURL, mediaBox: nil, nil) else { throw DeskError("无法读取页面。") }
        do {
            defer { ctx.closePDF() }
            for (index, page) in pages.enumerated() {
                try Task.checkCancellation()
                try autoreleasepool {
                    guard let original = doc.page(at: index) else { throw DeskError("缺少第 \(index+1) 页。") }
                    if original.annotations.contains(where: {
                        $0.widgetFieldType == .signature && $0.value(forAnnotationKey: .widgetValue) != nil
                    }) { throw DeskError("文档含有数字签名，请使用未签名的副本。") }
                    let size = PDFEngine.visibleSize(original)
                    var bounds = CGRect(origin: .zero, size: size)
                    let data = Data(bytes: &bounds, count: MemoryLayout<CGRect>.size)
                    ctx.beginPDFPage([kCGPDFContextMediaBox: data] as CFDictionary)
                    defer { ctx.endPDFPage() }
                    if page.isPicture && (margin > 0 || paper != .original) {
                        let native = try PDFEngine.dimensions(page)
                        let ratio = min((size.width - margin*2) / native.width, (size.height - margin*2) / native.height)
                        let w = native.width*ratio, h = native.height*ratio
                        bounds = CGRect(x: (size.width-w)/2, y: (size.height-h)/2, width: w, height: h)
                    }
                    page.drawNotes(ctx, in: bounds)
                }
            }
        }
        let notes = scratch.url("labels.pdf")
        let preserve = pages.reduce(into:Set<Unicode.Scalar>()) { values,page in
            for item in page.notes { values.formUnion(ChineseText.radicals(item.value)) }
        }
        try ChineseText.finish(overlay,to:notes,verbatim:preserve)
        try LocalPDF.run([source.path, "--overlay", notes.path, "--", url.path])
    }
}

extension NoteExport {
    /// Only finalized opaque pixels enter a fresh document. Never place a
    /// removable vector shape on top of the original private document.
    static func rasterize(_ pages: [Sheet], to url: URL, paper:PaperSize = .original, margin:CGFloat = 0,
                          edge:Int = 2800) throws {
        guard let pdf = CGContext(url as CFURL, mediaBox: nil, nil) else {
            throw DeskError("无法生成遮盖副本。")
        }
        do {
            defer { pdf.closePDF() }
            let inputs = PDFEngine.Documents()
            for page in pages {
                try Task.checkCancellation()
                try autoreleasepool {
                    let image = try PDFEngine.preview(page, maxPixels:edge,files:inputs)
                    guard let source = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
                          let opaque = CGContext(data: nil, width: source.width, height: source.height,
                                                 bitsPerComponent: 8, bytesPerRow: 0,
                                                 space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                                 bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
                    else { throw DeskError("页面过大，无法完成遮盖。") }
                    let pixels = CGRect(x: 0, y: 0, width: source.width, height: source.height)
                    opaque.setFillColor(CGColor(gray: 1, alpha: 1))
                    opaque.fill(pixels)
                    opaque.draw(source, in: pixels)
                    for item in page.notes where item.kind == .cover { item.draw(opaque, in: pixels, crop: page.crop) }
                    guard let flattened = opaque.makeImage() else { throw DeskError("无法生成完整的遮盖图像。") }
                    let native = try PDFEngine.dimensions(page)
                    let ratio = min(1, 14_400 / max(native.width, native.height))
                    var bounds = CGRect(x: 0, y: 0, width: native.width * ratio, height: native.height * ratio)
                    var content = bounds
                    if page.isPicture && (margin > 0 || paper != .original) {
                        let placement = try paper.placement(of:native,margin:margin)
                        bounds = placement.paper
                        content = placement.image
                    }
                    let data = Data(bytes: &bounds, count: MemoryLayout<CGRect>.size)
                    pdf.beginPDFPage([kCGPDFContextMediaBox: data] as CFDictionary)
                    if content != bounds {
                        pdf.setFillColor(CGColor(gray:1,alpha:1))
                        pdf.fill(bounds)
                    }
                    pdf.draw(flattened, in: content)
                    pdf.endPDFPage()
                }
            }
        }
        guard let check = PDFDocument(url: url), check.pageCount == pages.count else { throw DeskError("无法校验遮盖副本。") }
        for i in pages.indices {
            guard let page = check.page(at: i), page.annotations.isEmpty, page.numberOfCharacters == 0 else {
                throw DeskError("未能验证遮盖效果，已停止导出。")
            }
        }
    }
}
