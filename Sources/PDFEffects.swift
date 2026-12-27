import AppKit
import CoreText
import PDFKit

enum PDFEffects {
    private struct Failure: LocalizedError {
        let message: String
        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }

    // Change image streams only. Redrawing text can change CJK Unicode mappings.
    static func compress(_ input: URL, to output: URL, level: Int, limitKB:Int = 1000, imageEdge:Int? = nil) throws {
        guard (-1...3).contains(level), level != 3 || (1...1_000_000).contains(limitKB) else {
            throw DeskError("文件上限应为 1 到 1000000 KB。")
        }
        try process(input, output) { _, temp in
            try PDFImages.optimize(input, to: temp, level: level, limitKB:limitKB,imageEdge:imageEdge)
            let old = try input.resourceValues(forKeys: [.fileSizeKey]).fileSize
            let new = try temp.resourceValues(forKeys: [.fileSizeKey]).fileSize
            if let old, let new, new >= old {
                try FileManager.default.removeItem(at: temp)
                try FileManager.default.copyItem(at: input, to: temp)
            }
        }
    }

    static func mark(_ input: URL, to output: URL, text: String, opacity: CGFloat,
                     tiled: Bool, numbered: Bool, previewIndex: Int? = nil, previewTotal: Int? = nil) throws {
        let options = MarkOptions(text:text,opacity:opacity,tiled:tiled,numbered:numbered)
        try mark(input,to:output,options:options,previewIndex:previewIndex,previewTotal:previewTotal)
    }

    static func mark(_ input:URL,to output:URL,options:MarkOptions,previewIndex:Int? = nil,previewTotal:Int? = nil) throws {
        try process(input, output) { document, temp in
            guard options.usable else {
                return try FileManager.default.copyItem(at: input, to: temp)
            }
            var logo:CGImage?
            if options.mode == .image && options.hasWatermark {
                guard let data = options.logo, let source = CGImageSourceCreateWithData(data as CFData,nil),
                      let cg = CGImageSourceCreateImageAtIndex(source,0,nil) else { throw DeskError("图片水印无法读取。") }
                logo = cg
            }
            let scratch = try Scratch()
            defer { scratch.clean() }
            let layer = scratch.url("layer.pdf")
            guard let context = CGContext(layer as CFURL, mediaBox: nil, nil) else {
                throw Failure("无法创建 PDF，请检查可用空间。")
            }
            do {
            defer { context.closePDF() }
            for index in 0..<document.pageCount {
                try Task.checkCancellation()
                try autoreleasepool {
                    guard let page = document.page(at: index) else { throw Failure("无法读取第 \(index + 1) 页。") }
                    if page.annotations.contains(where: {
                        $0.widgetFieldType == .signature && $0.value(forAnnotationKey: .widgetValue) != nil
                    }) {
                        throw Failure("文档含有数字签名，添加水印或页码会使签名失效，请使用未签名的副本。")
                    }
                    let transform = page.transform(for: .cropBox)
                    let size = page.bounds(for: .cropBox).applying(transform).size
                    guard size.width > 0, size.height > 0, size.width.isFinite, size.height.isFinite else {
                        throw Failure("第 \(index + 1) 页尺寸无效。")
                    }
                    var bounds = CGRect(origin: .zero, size: size)
                    let data = Data(bytes: &bounds, count: MemoryLayout<CGRect>.size)
                    context.beginPDFPage([kCGPDFContextMediaBox: data] as CFDictionary)
                    defer { context.endPDFPage() }
                    let position = previewIndex ?? index+1
                    let total = previewTotal ?? document.pageCount
                    if options.skipCover && position == 1 { return }
                    if options.hasWatermark { watermark(options,logo:logo,in:bounds,context:context) }
                    runningHeads(options,index:position,total:total,in:bounds,context:context)
                }
            }
            }
            let mapped = scratch.url("text-layer.pdf")
            let literal = options.caption + options.header + options.footer + options.prefix
            try ChineseText.finish(layer,to:mapped,verbatim:ChineseText.radicals(literal))
            try LocalPDF.run([input.path, "--overlay", mapped.path, "--", temp.path])
        }
    }

    private static func process(_ input: URL, _ output: URL, apply: (PDFDocument, URL) throws -> Void) throws {
        let files = FileManager.default
        guard output.isFileURL, !files.fileExists(atPath: output.path) else {
            throw Failure("输出文件已存在或位置不可用，请另选文件名。")
        }
        guard let document = PDFDocument(url: input), !document.isLocked, document.pageCount > 0,
              document.allowsDocumentChanges, document.allowsCopying else {
            throw Failure("无法编辑 PDF，请检查文件完整性和编辑权限。")
        }
        let temp = output.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).pdf")
        defer { try? files.removeItem(at: temp) }
        try Task.checkCancellation()
        try apply(document, temp)
        try Task.checkCancellation()
        guard let result = CGPDFDocument(temp as CFURL), result.numberOfPages == document.pageCount,
              result.page(at: document.pageCount) != nil else {
            throw Failure("导出的 PDF 不完整，请检查磁盘空间。")
        }
        try files.moveItem(at: temp, to: output)
    }

    // Draw text with Core Text so CJK fallback fonts are embedded into the PDF.
    private struct Label {
        let line: CTLine
        let ink: CGRect

        init(_ text: String, fontSize: CGFloat, color:NSColor) {
            let value = NSAttributedString(string: text, attributes: [
                .font: NSFont.systemFont(ofSize: fontSize, weight: .semibold),
                .foregroundColor: color
            ])
            line = CTLineCreateWithAttributedString(value)
            ink = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        }

        func draw(_ context: CGContext, center: CGPoint, scale: CGFloat, angle: CGFloat = 0) {
            guard !ink.isEmpty, !ink.isInfinite, scale.isFinite, scale > 0 else { return }
            context.saveGState()
            context.translateBy(x: center.x, y: center.y)
            context.rotate(by: angle)
            context.scaleBy(x: scale, y: scale)
            context.textMatrix = .identity
            context.textPosition = CGPoint(x: -ink.midX, y: -ink.midY)
            CTLineDraw(line, context)
            context.restoreGState()
        }
    }

    private static func watermark(_ options:MarkOptions,logo:CGImage?,in bounds:CGRect,context:CGContext) {
        let color = options.color == .black ? NSColor(white:0.2,alpha:1) : options.color.value
        let label = Label(options.caption,fontSize:60,color:color)
        let native = logo.map { CGSize(width:$0.width,height:$0.height) } ?? label.ink.size
        guard native.width > 0, native.height > 0 else { return }
        let columns = options.tiled ? (bounds.width > bounds.height ? 4 : 3) : 1
        let rows = options.tiled ? (bounds.width > bounds.height ? 3 : 4) : 1
        let width = bounds.width / CGFloat(columns), height = bounds.height / CGFloat(rows)
        let angle = options.angle * .pi/180
        let box = CGRect(origin:.zero,size:native).applying(CGAffineTransform(rotationAngle:angle))
        let fit = min(width/box.width,height/box.height)
        let base = logo == nil ? min(fit*0.75,min(width,height)*0.14/60) : fit*0.49
        let factor = min(fit*0.98,base*options.scale)
        context.saveGState()
        context.setAlpha(min(1,max(0,options.opacity)))
        for row in 0..<rows {
            for col in 0..<columns {
                let center = CGPoint(x:(CGFloat(col)+0.5)*width, y:(CGFloat(row)+0.5)*height)
                if let logo {
                    context.saveGState()
                    context.translateBy(x:center.x,y:center.y)
                    context.rotate(by:angle)
                    context.scaleBy(x:factor,y:factor)
                    context.draw(logo,in:CGRect(x:-native.width/2,y:-native.height/2,width:native.width,height:native.height))
                    context.restoreGState()
                } else { label.draw(context,center:center,scale:factor,angle:angle) }
            }
        }
        context.restoreGState()
    }

    private static func runningHeads(_ options:MarkOptions,index:Int,total:Int,in bounds:CGRect,context:CGContext) {
        let font = 0.022*min(bounds.width,bounds.height)
        let gap = font*1.7
        let start = gap, end = bounds.width-gap
        let number = options.number(at:index,total:total)
        func draw(_ text:String,top:Bool,side:Int,from:CGFloat,to:CGFloat) {
            guard !text.isEmpty else { return }
            let label = Label(text,fontSize:font,color:NSColor(white:0.15,alpha:1))
            guard !label.ink.isEmpty, to > from else { return }
            let scale = min(1,(to-from)/label.ink.width)
            let w = label.ink.width*scale, h = label.ink.height*scale
            let x = side < 0 ? from+w/2 : (side == 0 ? (from+to)/2 : to-w/2)
            let center = CGPoint(x:x,y:top ? bounds.maxY-gap : gap)
            let background = CGRect(x:center.x-w/2,y:center.y-h/2,width:w,height:h)
                .insetBy(dx:-font*0.55,dy:-font*0.32)
            context.setFillColor(CGColor(gray:1,alpha:0.84))
            context.addPath(CGPath(roundedRect:background,cornerWidth:font/3,cornerHeight:font/3,transform:nil))
            context.fillPath()
            label.draw(context,center:center,scale:scale)
        }
        for top in [true,false] {
            let text = (top ? options.header : options.footer).trimmingCharacters(in:.whitespacesAndNewlines)
            if number.isEmpty || options.position.isTop != top {
                draw(text,top:top,side:0,from:start,to:end)
                continue
            }
            let side = options.position.side(index)
            if text.isEmpty { draw(number,top:top,side:side,from:start,to:end); continue }
            let width = end-start
            if side == 0 {
                draw(number,top:top,side:0,from:start+width*0.32,to:start+width*0.68)
                draw(text,top:top,side:-1,from:start,to:start+width*0.28)
            } else if side < 0 {
                draw(number,top:top,side:-1,from:start,to:start+width*0.4)
                draw(text,top:top,side:1,from:start+width*0.46,to:end)
            } else {
                draw(number,top:top,side:1,from:start+width*0.6,to:end)
                draw(text,top:top,side:-1,from:start,to:start+width*0.54)
            }
        }
    }
}
