import AppKit
import CoreText
import PDFKit

/// Plain text is decoded locally. Markdown is typeset using Core Text without
/// opening web views, resolving links or fetching any external resources.
enum TextInput {
    static let types = ["txt", "md", "markdown"]
    static let delimited = ["csv", "tsv"]
    static func table(_ file: URL) throws -> [[String]] {
        let text = try read(file)
        let delimiter: Unicode.Scalar = file.pathExtension.lowercased() == "tsv" ? "\t" : ","
        enum Mode { case field, quoted, closed }
        var state = Mode.field, rows = [[String]](), row = [String](), cell = ""
        let error = DeskError("请检查“\(file.lastPathComponent)”中的引号和列分隔符。")
        var fields = 0
        func finishField() throws {
            fields += 1
            guard row.count < 16_384 else { throw DeskError("列数超出表格限制。") }
            guard fields <= 2_000_000, rows.count < 1_048_576 else { throw DeskError("表格较大，请分批导入。") }
            row.append(cell)
            cell = ""
        }
        for (i, c) in text.unicodeScalars.enumerated() {
            if i % 4096 == 0 { try Task.checkCancellation() }
            if state == .quoted {
                if c == "\"" { state = .closed }
                else { cell.unicodeScalars.append(c) }
            } else if c == delimiter || c == "\n" {
                try finishField()
                state = .field
                if c == "\n" { rows.append(row); row = [] }
            } else if c == "\"" && state == .closed {
                cell.unicodeScalars.append(c)
                state = .quoted
            } else if c == "\"" && cell.isEmpty {
                state = .quoted
            } else if state == .closed {
                if c != " " { throw error }
            } else { cell.unicodeScalars.append(c) }
        }
        guard state != .quoted else { throw error }
        if !row.isEmpty || !cell.isEmpty || state == .closed { try finishField(); rows.append(row) }
        guard !rows.isEmpty else { throw DeskError("表格为空。") }
        return rows
    }
    static func read(_ file: URL) throws -> String {
        guard ExportJob.bytes(file) < 32_000_000 else { throw DeskError("文本较大，请分段导入。") }
        let data = try Data(contentsOf: file)
        let gb = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
        let value: String?
        if data.starts(with: [0xff, 0xfe]) || data.starts(with: [0xfe, 0xff]) {
            value = String(data: data, encoding: .utf16)
        } else {
            value = String(data: data, encoding: .utf8) ?? String(data: data, encoding: gb)
        }
        guard var text = value,
              !text.unicodeScalars.contains(where: { $0.value < 32 && ![9,10,12,13].contains($0.value) })
        else { throw DeskError("无法读取文本编码。请检查文件或另存为 UTF-8。") }
        if text.first == "\u{feff}" { text.removeFirst() }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw DeskError("文字文件为空。") }
        return text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
    }

    private static let navy = NSColor(srgbRed: 0.10, green: 0.15, blue: 0.26, alpha: 1)
    private static let accent = NSColor(srgbRed: 0.20, green: 0.26, blue: 0.63, alpha: 1)
    private static func style(_ size: CGFloat, bold: Bool = false, code: Bool = false, color: NSColor = navy,
                              indent: CGFloat = 0) -> [NSAttributedString.Key:Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.paragraphSpacing = size > 14 ? 10 : 5
        paragraph.lineSpacing = 3.5
        paragraph.headIndent = indent
        paragraph.tabStops = []
        paragraph.defaultTabInterval = 110
        let font = code ? NSFont.monospacedSystemFont(ofSize: size, weight: .regular) :
            NSFont.systemFont(ofSize: size, weight: bold ? .semibold : .regular)
        return [.font: font, .foregroundColor: color, .paragraphStyle: paragraph]
    }
    private static func markdown(_ source: String) throws -> NSAttributedString {
        let result = NSMutableAttributedString()
        var code = false, previousBlank = false
        let lines = source.components(separatedBy: "\n")
        for (i, original) in lines.enumerated() {
            try Task.checkCancellation()
            var text = original.trimmingCharacters(in: .whitespaces)
            if text.hasPrefix("\u{60}\u{60}\u{60}") || text.hasPrefix("~~~") { code.toggle(); continue }
            if !code && text.isEmpty {
                if !previousBlank { result.append(NSAttributedString(string: "\n", attributes: style(5))) }
                previousBlank = true
                continue
            }
            previousBlank = false
            var size: CGFloat = 12, bold = false, indent: CGFloat = 0
            var color = navy
            let number = text.prefix(while: { $0 == "#" }).count
            if code {
                text = original
                size = 10.5
            } else if (1...6).contains(number), text.dropFirst(number).first == " " {
                text = String(text.dropFirst(number+1))
                size = [24,19,16,14,13,12][number-1]
                bold = true
            } else if text.hasPrefix("> ") {
                color = accent
                text = "│  " + text.dropFirst(2)
                indent = 14
            } else if ["- ","* ","+ "].contains(String(text.prefix(2))) {
                text = "•  " + text.dropFirst(2)
                indent = 14
            } else if text.hasPrefix("|"), text.hasSuffix("|"), text.count >= 2 {
                if text.allSatisfy({ "| :-".contains($0) }) && text.contains("---") { continue }
                let next = i + 1
                bold = next < lines.count && lines[next].contains("---") && lines[next].contains("|")
                let cells = text.dropFirst().dropLast().split(separator: "|", omittingEmptySubsequences: false)
                text = cells.map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: "\t")
            }
            let standard = style(size, bold: bold, code: code, color: color, indent: indent)
            if !code && text.rangeOfCharacter(from: CharacterSet(charactersIn: "[]*_\\\u{60}~&")) != nil,
               let parsed = try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) {
                for run in parsed.runs {
                    let isBold = run.inlinePresentationIntent?.contains(.stronglyEmphasized) == true
                    let isCode = run.inlinePresentationIntent?.contains(.code) == true
                    let attrs = style(size, bold: bold || isBold, code: isCode, color: run.link == nil ? color : accent, indent: indent)
                    result.append(NSAttributedString(string: String(parsed[run.range].characters), attributes: attrs))
                }
            } else { result.append(NSAttributedString(string: text, attributes: standard)) }
            result.append(NSAttributedString(string: "\n", attributes: standard))
        }
        return result
    }

    static func convert(_ file: URL, to target: URL) throws {
        guard try FileStamp(target) == nil else { throw DeskError("目标文件已存在。") }
        let source = try read(file)
        let content = file.pathExtension.lowercased() == "txt" ? NSAttributedString(string: source, attributes: style(12)) :
            try markdown(source)
        guard content.length > 0 else { throw DeskError("没有可排版的文字。") }
        let scratch = try Scratch()
        defer { scratch.clean() }
        let proof = scratch.url("text.pdf")
        var paper = CGRect(x: 0, y: 0, width: 595.28, height: 841.89)
        guard let pdf = CGContext(proof as CFURL, mediaBox: &paper, nil) else { throw DeskError("无法创建文字页面。") }
        let frame = CGPath(rect: paper.insetBy(dx: 52, dy: 54), transform: nil)
        let setter = CTFramesetterCreateWithAttributedString(content)
        var index = 0, pageCount = 0
        do {
            defer { pdf.closePDF() }
            while index < content.length {
                try Task.checkCancellation()
                try autoreleasepool {
                    let page = CTFramesetterCreateFrame(setter, CFRange(location: index, length: 0), frame, nil)
                    let visible = CTFrameGetVisibleStringRange(page)
                    guard visible.length > 0 && visible.location == index else { throw DeskError("文字行过长，无法分页。") }
                    pdf.beginPDFPage(nil)
                    pdf.textMatrix = .identity
                    CTFrameDraw(page, pdf)
                    pdf.endPDFPage()
                    index += visible.length
                    pageCount += 1
                }
            }
        }
        guard CGPDFDocument(proof as CFURL)?.numberOfPages == pageCount else { throw DeskError("文字分页失败。") }
        try ChineseText.finish(proof,to:target,verbatim:ChineseText.radicals(source))
    }
}
