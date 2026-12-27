import AppKit
import ImageIO
import UniformTypeIdentifiers

/// Self-contained Open XML writer for slide decks and tables.
enum OfficeWriter {
    private struct Failure: LocalizedError {
        let message: String
        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }

    static let base = "http://schemas.openxmlformats.org"
    static let rel = "\(base)/officeDocument/2006/relationships"
    private static let excel = "\(base)/spreadsheetml/2006/main"
    static let drawing = "\(base)/drawingml/2006/main"
    private static let xmlns = """
    xmlns:p="\(base)/presentationml/2006/main" xmlns:a="\(drawing)" xmlns:r="\(rel)"
    """

    struct Package {
        let folder: URL
        var overrides = ""

        func file(_ path: String) throws -> URL {
            let url = folder.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            return url
        }

        mutating func xml(_ path: String, _ body: String, type: String? = nil) throws {
            if let type {
                overrides += #"<Override PartName="/\#(path)" ContentType="application/vnd.openxmlformats-officedocument.\#(type)+xml"/>"#
            }
            let header = #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?>"#
            try (header + body).write(to: file(path), atomically: false, encoding: .utf8)
        }

        mutating func links(_ path: String, _ entries: [(String, String)]) throws {
            var xmlText = "<Relationships xmlns=\"\(base)/package/2006/relationships\">"
            for (i, pair) in entries.enumerated() {
                xmlText += #"<Relationship Id="rId\#(i + 1)" Type="\#(rel)/\#(pair.0)" Target="\#(pair.1)"/>"#
            }
            try xml(path, xmlText + "</Relationships>")
        }
    }

    static func package(_ output: URL, main: String, _ build: (inout Package) throws -> Void) throws {
        try Task.checkCancellation()
        let fm = FileManager.default
        guard output.isFileURL, !fm.fileExists(atPath: output.path) else {
            throw Failure("目标文件已存在或位置不可用，请换一个名称。")
        }
        let dir = fm.temporaryDirectory.appendingPathComponent("FileToolkit-\(UUID().uuidString)")
        try fm.createDirectory(at: dir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: dir) }
        var pkg = Package(folder: dir.appendingPathComponent("content"))
        try pkg.links("_rels/.rels", [("officeDocument", main)])
        try build(&pkg)
        try Task.checkCancellation()
        try pkg.xml("[Content_Types].xml", """
        <Types xmlns="\(base)/package/2006/content-types">
        <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
        <Default Extension="xml" ContentType="application/xml"/>
        <Default Extension="png" ContentType="image/png"/>
        \(pkg.overrides)</Types>
        """)
        let archive = dir.appendingPathComponent("output.zip")
        let process = Process()
        process.currentDirectoryURL = pkg.folder
        process.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        process.arguments = ["-q", "-X", "-r", "-D", archive.path, "."]
        process.environment = ["COPYFILE_DISABLE": "1"]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try ProcessRunner.run(process,seconds:300,timeout:"打包 Office 文件超时，请分批导出。")
        guard process.terminationReason == .exit && process.terminationStatus == 0 else { throw Failure("无法生成 Office 文件，请检查可用空间。") }
        try fm.moveItem(at: archive, to: output)
    }

    // MARK: - Workbooks

    static func column(_ index: Int) -> String {
        var value = index + 1, name = ""
        while value > 0 {
            value -= 1
            name = String(UnicodeScalar(65 + value % 26)!) + name
            value /= 26
        }
        return name
    }

    static func escaped(_ value: String) throws -> String {
        guard value.utf16.count <= 32767 else { throw Failure("单个单元格内容超过 Excel 的 32767 字符限制。") }
        if !value.utf8.contains(where: {
            $0 < 32 || $0 == 38 || $0 == 60 || $0 == 62 || $0 == 95 || $0 == 239
        }) { return value }
        var text = value
        if value.contains("_x") {
            text = value.replacingOccurrences(of: "_(?=x[0-9a-fA-F]{4}_)", with: "_x005F_", options: .regularExpression)
        }
        let clean = text.unicodeScalars.filter { scalar in
            let n = scalar.value
            return (n >= 32 && n != 0xFFFE && n != 0xFFFF) || n == 9 || n == 10 || n == 13
        }
        return String(clean).replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\r", with: "&#13;")
    }

    // Use the Excel whitespace extension only for text whose edge
    // whitespace would otherwise be lost by some spreadsheet readers.
    static func inlineText(_ value:String) throws -> String {
        func space(_ c:UInt8?) -> Bool { c==32 || c==9 || c==10 || c==13 }
        let start=space(value.utf8.first) || space(value.utf8.last) ? "<t xml:space=\"preserve\">":"<t>"
        return "<is>"+start+(try escaped(value))+"</t></is>"
    }

    // Only opt in to plain decimals. Do not interpret formulas, dates, IDs with
    // leading zeroes, long account numbers or scientific notation.
    static func decimalPlaces(_ value: String) -> Int? {
        guard !value.isEmpty, value.utf8.count <= 17 else { return nil }
        let digits = value.dropFirst(value.first == "-" ? 1 : 0)
        let parts = digits.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...2).contains(parts.count), parts[0].count <= 10, parts[0].count == 1 || parts[0].first != "0",
              parts.allSatisfy({ !$0.isEmpty && $0.utf8.allSatisfy { (48...57).contains($0) } }) else { return nil }
        let decimals = parts.count == 2 ? parts[1].count : 0
        guard parts[0].count + decimals <= 15 else { return nil }
        return decimals
    }

    private static func numberStyles(_ pkg: inout Package) throws {
        let patterns = (1...14).map { d in
            #"<numFmt numFmtId="\#(163+d)" formatCode="0.\#(String(repeating: "0", count: d))"/>"#
        }.joined()
        let styles = (0...14).map { d in
            #"<xf numFmtId="\#(d == 0 ? 0 : 163+d)" fontId="0" fillId="0" borderId="0" xfId="0" applyNumberFormat="1"/>"#
        }.joined()
        try pkg.xml("xl/styles.xml", """
        <styleSheet xmlns="\(excel)"><numFmts count="14">\(patterns)</numFmts>
        <fonts count="1"><font><sz val="11"/><name val="Calibri"/></font></fonts>
        <fills count="2"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill></fills>
        <borders count="1"><border><left/><right/><top/><bottom/><diagonal/></border></borders>
        <cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>
        <cellXfs count="15">\(styles)</cellXfs>
        <cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles>
        </styleSheet>
        """, type: "spreadsheetml.styles")
    }

    static func workbook(_ tables: [[[String]]], to output: URL, numeric: Bool = false,
                         collected:Bool = false,filterHeader:Bool = false) throws {
        guard !tables.isEmpty else { throw Failure("没有可导出的工作表。") }
        try package(output, main: "xl/workbook.xml") { pkg in
            var sheets = "", links: [(String, String)] = []
            for (i, rows) in tables.enumerated() {
                try Task.checkCancellation()
                let n = i + 1, file = "worksheets/sheet\(n).xml"
                let title = collected && tables.count == 1 ? "汇总" : "第 \(n) 页"
                sheets += #"<sheet name="\#(title)" sheetId="\#(n)" r:id="rId\#(n)"/>"#
                links.append(("worksheet", file))
                let count = rows.map(\.count).max() ?? 0
                guard count <= 16_384, rows.count <= 1_048_576 else { throw Failure("行数或列数超出 Excel 限制。") }
                var widths = [Int](repeating: 12, count: count)
                var data = ""
                for (r, row) in rows.enumerated() {
                    if r % 200 == 0 { try Task.checkCancellation() }
                    data += #"<row r="\#(r + 1)">"#
                    for (c, value) in row.enumerated() where !value.isEmpty {
                        let width = value.unicodeScalars.reduce(0) { $0 + ($1.isASCII ? 1 : 2) }
                        widths[c] = max(widths[c], min(75, width + 3))
                        if numeric, let places = decimalPlaces(value) {
                            data += #"<c r="\#(column(c))\#(r + 1)" t="n" s="\#(places)"><v>\#(value)</v></c>"#
                            continue
                        }
                        // inlineStr is always literal, including formulas, URLs, and leading zeroes.
                        data += """
                        <c r="\(column(c))\(r + 1)" t="inlineStr">\(try inlineText(value))</c>
                        """
                    }
                    data += "</row>"
                }
                var cols = ""
                for (c, width) in widths.enumerated() {
                    cols += #"<col min="\#(c + 1)" max="\#(c + 1)" width="\#(width)" customWidth="1"/>"#
                }
                let columns = cols.isEmpty ? "" : "<cols>\(cols)</cols>"
                let filter = filterHeader && count > 0 && rows.count > 1
                let pane = filter ? #"<sheetViews><sheetView workbookViewId="0"><pane ySplit="1" topLeftCell="A2" activePane="bottomLeft" state="frozen"/></sheetView></sheetViews>"# : ""
                let criteria = filter ? #"<autoFilter ref="A1:\#(column(count-1))\#(rows.count)"/>"# : ""
                try pkg.xml("xl/" + file, """
                <worksheet xmlns="\(excel)">
                <sheetPr><pageSetUpPr fitToPage="1"/></sheetPr>
                \(pane)<sheetFormatPr defaultRowHeight="20"/>\(columns)<sheetData>\(data)</sheetData>\(criteria)
                <pageSetup paperSize="9" orientation="\(count >= 6 ? "landscape" : "portrait")" fitToWidth="1" fitToHeight="0"/>
                </worksheet>
                """, type: "spreadsheetml.worksheet")
            }
            if numeric {
                try numberStyles(&pkg)
                links.append(("styles", "styles.xml"))
            }
            try pkg.xml("xl/workbook.xml", """
            <workbook xmlns="\(excel)" xmlns:r="\(rel)"><sheets>\(sheets)</sheets></workbook>
            """, type: "spreadsheetml.sheet.main")
            try pkg.links("xl/_rels/workbook.xml.rels", links)
        }
    }

    // MARK: - Presentations

    private static func tree(_ content: String = "") -> String {
        """
        <p:cSld><p:spTree>
        <p:nvGrpSpPr><p:cNvPr id="1" name=""/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr>
        <p:grpSpPr/>\(content)</p:spTree></p:cSld>
        """
    }

    private static func master(_ pkg: inout Package) throws {
        try pkg.xml("ppt/slideMasters/slideMaster1.xml", """
        <p:sldMaster \(xmlns)>\(tree())
        <p:clrMap bg1="lt1" tx1="dk1" bg2="lt2" tx2="dk2" accent1="accent1" accent2="accent2"
        accent3="accent3" accent4="accent4" accent5="accent5" accent6="accent6" hlink="hlink" folHlink="folHlink"/>
        <p:sldLayoutIdLst><p:sldLayoutId id="2147483649" r:id="rId1"/></p:sldLayoutIdLst></p:sldMaster>
        """, type: "presentationml.slideMaster")
        try pkg.links("ppt/slideMasters/_rels/slideMaster1.xml.rels", [
            ("slideLayout", "../slideLayouts/slideLayout1.xml"), ("theme", "../theme/theme1.xml")
        ])
        try pkg.xml("ppt/slideLayouts/slideLayout1.xml", """
        <p:sldLayout \(xmlns) type="blank" preserve="1">\(tree())
        <p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr></p:sldLayout>
        """, type: "presentationml.slideLayout")
        try pkg.links("ppt/slideLayouts/_rels/slideLayout1.xml.rels", [("slideMaster", "../slideMasters/slideMaster1.xml")])

        let keys = ["dk1", "lt1", "dk2", "lt2", "accent1", "accent2", "accent3", "accent4",
                    "accent5", "accent6", "hlink", "folHlink"]
        let colors = ["000000", "FFFFFF", "1E3048", "EFF2F5", "335D96", "379580", "7E60AC", "C46157",
                      "BD873C", "4483AE", "24549F", "8558A6"]
        let scheme = zip(keys, colors).map { "<a:\($0)><a:srgbClr val=\"\($1)\"/></a:\($0)>" }.joined()
        let fonts = #"<a:latin typeface="Arial"/><a:ea typeface="Microsoft YaHei"/><a:cs typeface="Arial"/>"#
        let fill = #"<a:solidFill><a:schemeClr val="phClr"/></a:solidFill>"#
        let fills = String(repeating: fill, count: 3)
        let lines = [6350, 12700, 19050].map { "<a:ln w=\"\($0)\">\(fill)</a:ln>" }.joined()
        let effects = String(repeating: "<a:effectStyle><a:effectLst/></a:effectStyle>", count: 3)
        try pkg.xml("ppt/theme/theme1.xml", """
        <a:theme xmlns:a="\(drawing)" name="FileToolkit"><a:themeElements>
        <a:clrScheme name="FileToolkit">\(scheme)</a:clrScheme>
        <a:fontScheme name="FileToolkit"><a:majorFont>\(fonts)</a:majorFont><a:minorFont>\(fonts)</a:minorFont></a:fontScheme>
        <a:fmtScheme name="FileToolkit"><a:fillStyleLst>\(fills)</a:fillStyleLst><a:lnStyleLst>\(lines)</a:lnStyleLst>
        <a:effectStyleLst>\(effects)</a:effectStyleLst><a:bgFillStyleLst>\(fills)</a:bgFillStyleLst></a:fmtScheme>
        </a:themeElements></a:theme>
        """, type: "theme")
    }

    static func slides(_ pages: [Sheet], to output: URL, editable: Bool = false, forceOCR: Bool = false) throws {
        guard !pages.isEmpty else { throw Failure("没有可导出的幻灯片。") }
        try package(output, main: "ppt/presentation.xml") { pkg in
            try master(&pkg)
            var links = [("slideMaster", "slideMasters/slideMaster1.xml")]
            var ids = "", width = 0, height = 0, textCount = 0
            let documents = PDFEngine.Documents()
            for (i, page) in pages.enumerated() {
                try Task.checkCancellation()
                try autoreleasepool {
                    let n = i + 1, media = "media/image\(n).png", file = "slides/slide\(n).xml"
                    let preview = try PDFEngine.preview(page, maxPixels: 2560,files:documents)
                    guard let image = preview.cgImage(forProposedRect: nil, context: nil, hints: nil),
                          let dest = CGImageDestinationCreateWithURL(try pkg.file("ppt/" + media) as CFURL,
                                                                     UTType.png.identifier as CFString, 1, nil)
                    else { throw Failure("无法生成第 \(n) 页预览。") }
                    let boxes = editable ? try TextEngine.boxes(page, forceOCR: forceOCR,files:documents) : []
                    let text = try SlideText(image, boxes: boxes)
                    textCount += text.entries.count
                    CGImageDestinationAddImage(dest, text.background, nil)
                    guard CGImageDestinationFinalize(dest) else { throw Failure("无法写入第 \(n) 页。") }

                    // PowerPoint has one common page size. Follow page 1, then center every
                    // other page without stretching. The minimum slide edge is one inch.
                    if i == 0 {
                        let scale = 12_192_000.0 / Double(max(image.width, image.height))
                        width = max(914_400, Int((Double(image.width) * scale).rounded()))
                        height = max(914_400, Int((Double(image.height) * scale).rounded()))
                    }
                    let ratio = min(Double(width) / Double(image.width), Double(height) / Double(image.height))
                    let w = Int((Double(image.width) * ratio).rounded())
                    let h = Int((Double(image.height) * ratio).rounded())
                    let picture = """
                    <p:pic><p:nvPicPr><p:cNvPr id="2" name="第 \(n) 页"/>
                    <p:cNvPicPr><a:picLocks noChangeAspect="1"/></p:cNvPicPr><p:nvPr/></p:nvPicPr>
                    <p:blipFill><a:blip r:embed="rId2"/><a:stretch><a:fillRect/></a:stretch></p:blipFill>
                    <p:spPr><a:xfrm><a:off x="\((width - w)/2)" y="\((height - h)/2)"/><a:ext cx="\(w)" cy="\(h)"/></a:xfrm>
                    <a:prstGeom prst="rect"><a:avLst/></a:prstGeom></p:spPr></p:pic>
                    """
                    let frame = CGRect(x: (width-w)/2, y: (height-h)/2, width: w, height: h)
                    let contents = picture + text.shapes(frame: frame)
                    try pkg.xml("ppt/" + file, """
                    <p:sld \(xmlns)>\(tree(contents))<p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr></p:sld>
                    """, type: "presentationml.slide")
                    try pkg.links("ppt/slides/_rels/slide\(n).xml.rels",
                                  [("slideLayout", "../slideLayouts/slideLayout1.xml"), ("image", "../" + media)])
                    links.append(("slide", file))
                    ids += #"<p:sldId id="\#(256 + i)" r:id="rId\#(n + 1)"/>"#
                }
            }
            if editable && textCount == 0 { throw Failure("找不到可编辑文字。可改用“整页图片”。") }
            try pkg.links("ppt/_rels/presentation.xml.rels", links)
            try pkg.xml("ppt/presentation.xml", """
            <p:presentation \(xmlns)>
            <p:sldMasterIdLst><p:sldMasterId id="2147483648" r:id="rId1"/></p:sldMasterIdLst>
            <p:sldIdLst>\(ids)</p:sldIdLst><p:sldSz cx="\(width)" cy="\(height)" type="custom"/>
            <p:notesSz cx="6858000" cy="9144000"/></p:presentation>
            """, type: "presentationml.presentation.main")
        }
    }
}
