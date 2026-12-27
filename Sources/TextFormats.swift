import AppKit

enum TextFormats {
    typealias Grid = [[String]]
    static func write(_ pages: [Grid], as tool: Tool, to url: URL) throws {
        try Task.checkCancellation()
        let data: Data
        switch tool {
        case .csv:
            let output = pages.map { grid in
                grid.map { row in row.map(csvCell).joined(separator: ",") }.joined(separator: "\r\n")
            }.joined(separator: "\r\n\r\n")
            data = Data(("\u{feff}" + output + "\r\n").utf8)
        case .html:
            data = Data(html(pages).utf8)
        case .markdown:
            let blocks = pages.map { grid in
                groups(grid).map { block in
                    if block.count == 1 { return block[0].map(escapedMarkdown).joined(separator: "  ") }
                    var lines = block.map { "| " + $0.map(escapedMarkdown).joined(separator: " | ") + " |" }
                    lines.insert("|" + String(repeating: " --- |", count: block[0].count), at: 1)
                    return lines.joined(separator: "\n")
                }.joined(separator: "\n\n")
            }
            data = Data((blocks.joined(separator: "\n\n---\n\n") + "\n").utf8)
        case .rtf:
            let value = pages.map { rows in
                rows.map { $0.joined(separator: "\t") }.joined(separator: "\n")
            }.joined(separator: "\n\u{c}\n")
            let style = NSMutableParagraphStyle()
            style.paragraphSpacing = 6
            style.lineSpacing = 3
            style.defaultTabInterval = 110
            style.tabStops = []
            let text = NSAttributedString(string: value, attributes: [.font: NSFont.systemFont(ofSize: 12),
                                                                     .paragraphStyle: style])
            data = try text.data(from: NSRange(location: 0, length: text.length),
                                 documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
        default: throw DeskError("未知文字格式。")
        }
        try Task.checkCancellation()
        try data.write(to: url, options: .withoutOverwriting)
    }

    // Only ordinary signed decimals pass through unprefixed. Quoting alone
    // does not stop spreadsheet programs from interpreting a formula.
    static func csvCell(_ value: String) -> String {
        let starts = CharacterSet.whitespacesAndNewlines.union(.controlCharacters)
            .union(CharacterSet(charactersIn: "\u{feff}\u{200b}"))
        let trimmed = value.trimmingCharacters(in: starts)
        var prefix = ""
        if let ch = trimmed.first, "=+-@＝＋－＠".contains(ch), OfficeWriter.decimalPlaces(value) == nil {
            prefix = "\t"
        }
        return "\"" + prefix + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    // Keep prose as paragraphs. Adjacent multi-column rows form one table.
    static func groups(_ grid: Grid) -> [Grid] {
        var chunks = [Grid]()
        for row in grid {
            if row.count > 1, row.count <= 63, chunks.last?.last?.count == row.count {
                chunks[chunks.count-1].append(row)
            } else { chunks.append([row]) }
        }
        return chunks
    }

    static func escapedHTML(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
    }
    static func escapedMarkdown(_ text: String) -> String {
        var value = ""
        for c in text {
            switch c {
            case "<": value += "&lt;"
            case ">": value += "&gt;"
            case "&": value += "&amp;"
            default:
                if "\\\u{60}*_{}[]()#+!|~".contains(c) || (value.isEmpty && c == "-") { value.append("\\") }
                value.append(c)
            }
        }
        return value
    }

    private static func html(_ pages: [Grid]) -> String {
        var doc = """
        <!doctype html><html lang="zh-CN"><head><meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; base-uri 'none'">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <title>文档</title><style>
        body{font:16px/1.72 system-ui,sans-serif;max-width:50rem;color:#192541;margin:auto;padding:3vw 5vw}
        section{overflow:auto;padding:1.5em 0;break-after:page}
        section+section{border-top:1px solid #cad3e4}
        p,td,th{white-space:pre-wrap;overflow-wrap:anywhere}
        table{border-collapse:collapse;margin:1em 0;width:100%}
        th,td{text-align:start;padding:.55em .8em;border:1px solid #d8deea}
        th{background:#eff3fa}tr{break-inside:avoid}
        @media print{body{padding:0}section{overflow:visible}section:last-child{break-after:auto}}
        </style></head><body>
        """
        for (i, grid) in pages.enumerated() {
            doc += "<section aria-label=\"第 \(i+1) 页\">"
            for block in groups(grid) {
                if block.count == 1 { doc += "<p>\(escapedHTML(block[0].joined(separator: "    ")))</p>\n"; continue }
                doc += "<table>"
                for (r, row) in block.enumerated() {
                    let cell = r == 0 ? "th" : "td"
                    doc += "<tr>" + row.map { "<\(cell)>" + escapedHTML($0) + "</\(cell)>" }.joined() + "</tr>\n"
                }
                doc += "</table>\n"
            }
            doc += "</section>\n"
        }
        return doc + "</body></html>"
    }
}
