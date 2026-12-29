import AppKit
import ImageIO
import UniformTypeIdentifiers

/// NSImage can draw SVG paths directly into a Quartz bitmap or PDF. Validate a
/// bounded, self-contained document first. Never give the renderer a base URL.
struct SVGImage {
    private let image: NSImage
    var size: CGSize { image.size }

    init(_ url: URL) throws {
        let invalid = DeskError("无法读取“\(url.lastPathComponent)”的 SVG 尺寸或图形。")
        let limit = 12 * 1024 * 1024
        try Task.checkCancellation()
        let input = try FileHandle(forReadingFrom: url)
        defer { try? input.close() }
        guard let data = try input.read(upToCount: limit + 1), !data.isEmpty, data.count <= limit else {
            throw DeskError("请使用不超过 12 MB 的静态 SVG。")
        }
        guard let xml = String(data: data, encoding: .utf8), !xml.contains("\0"),
              !xml.contains("<!DOCTYPE"), !xml.contains("<!ENTITY"),
              let document = try? XMLDocument(xmlString: xml, options: [.nodeLoadExternalEntitiesNever]),
              let root = document.rootElement(), root.name == "svg" else { throw invalid }
        try Self.validate(root)
        try Self.normalizeCanvas(root)
        // Serialize the checked element only. This excludes any stylesheet
        // processing instructions or encoding declarations outside the root.
        let normalized = Data(root.xmlString.utf8)
        guard let image = NSImage(data: normalized), image.isValid,
              image.size.width.isFinite, image.size.height.isFinite,
              min(image.size.width, image.size.height) >= 0.0001,
              max(image.size.width, image.size.height) <= 100_000 else { throw invalid }
        image.cacheMode = .never
        self.image = image
    }

    /// A viewBox supplies a ratio when one or both viewport lengths are
    /// missing. AppKit otherwise takes the missing length literally from
    /// viewBox, which can distort a one-sided width or height declaration.
    private static func normalizeCanvas(_ root: XMLElement) throws {
        let issue = DeskError("请检查 SVG 的宽高和 viewBox。")
        func length(_ key: String) throws -> Double? {
            guard let raw = root.attribute(forName:key)?.stringValue else { return nil }
            var text = raw.trimmingCharacters(in:.whitespacesAndNewlines).lowercased()
            if text == "auto" || text.hasSuffix("%") { return nil }
            let units: [String:Double] = ["px":1, "pt":96/72, "pc":16, "mm":96/25.4, "cm":96/2.54, "in":96]
            let unit = String(text.suffix(2))
            if units[unit] != nil { text.removeLast(2) }
            guard let value = Double(text) else { throw issue }
            return value * (units[unit] ?? 1)
        }
        var width = try length("width"), height = try length("height")
        if let box = root.attribute(forName:"viewBox")?.stringValue {
            let fields = box.split { $0.isWhitespace || $0 == "," }
            let values = fields.compactMap { Double($0) }
            guard fields.count == 4, values.count == 4, values.allSatisfy({ abs($0) <= 1e8 }),
                  values[2] > 0, values[3] > 0 else { throw issue }
            if width == nil { width = height.map { $0 * values[2] / values[3] } ?? values[2] }
            if height == nil, let width { height = width * values[3] / values[2] }
        }
        let w = width ?? 300, h = height ?? 150
        guard (0.0001...100_000).contains(w), (0.0001...100_000).contains(h),
              max(w,h) / min(w,h) <= 1000 else { throw issue }
        for (key, value) in [("width",w),("height",h)] {
            if let attr = root.attribute(forName:key) { attr.stringValue = String(value) }
            else if let attr = XMLNode.attribute(withName:key,stringValue:String(value)) as? XMLNode { root.addAttribute(attr) }
        }
    }

    private static func embeddedPixels(_ value: String) throws -> Int {
        let parts = value.split(separator:",",maxSplits:1)
        let allowed = ["data:image/png;base64":UTType.png, "data:image/jpeg;base64":UTType.jpeg]
        guard parts.count == 2, let type = allowed[parts[0].lowercased()],
              let data = Data(base64Encoded:String(parts[1].filter { !$0.isWhitespace })),
              let source = CGImageSourceCreateWithData(data as CFData,nil),
              CGImageSourceGetType(source) as String? == type.identifier,
              CGImageSourceGetCount(source) == 1,
              let info = CGImageSourceCopyPropertiesAtIndex(source,0,nil) as? [CFString:Any],
              let w = info[kCGImagePropertyPixelWidth] as? Int, let h = info[kCGImagePropertyPixelHeight] as? Int,
              min(w,h)>0, max(w,h)<=100_000
        else { throw DeskError("请将 SVG 引用的图片嵌入为静态 PNG 或 JPG。") }
        return w*h
    }

    private static func validate(_ root: XMLElement) throws {
        let active = DeskError("SVG 包含外部资源、脚本或不支持的效果。请导出为独立的静态 SVG。")
        let complex = DeskError("SVG 结构过于复杂，请简化后重试。")
        let forbidden: Set<String> = ["script", "foreignobject", "filter", "feimage", "iframe", "object",
                                      "embed", "set", "audio", "video", "pattern", "include", "font-face-uri"]
        var count = 0, pixels = 0
        var ids: [String: XMLElement] = [:]
        var references: [ObjectIdentifier: String] = [:]
        func checkCSS(_ text: String) throws {
            let text = text.contains("/*") ? text.replacingOccurrences(of:#"(?s)/\*.*?\*/"#,with:"",options:.regularExpression) : text
            guard !text.contains("@"), !text.contains("\\"), !text.contains("/*") else { throw active }
            if text.localizedCaseInsensitiveContains("url") {
                let rest = text.replacingOccurrences(of: #"(?i)url\s*\(\s*['"]?#[\w:.-]+['"]?\s*\)"#,
                                                      with: "", options: .regularExpression)
                guard rest.range(of: #"(?i)url\s*\("#, options: .regularExpression) == nil else { throw active }
            }
        }
        func inspect(_ element: XMLElement, depth: Int) throws {
            count += 1
            if count % 128 == 0 { try Task.checkCancellation() }
            guard count <= 24_000, depth < 64 else { throw complex }
            let tag = (element.localName ?? "").lowercased()
            guard !forbidden.contains(tag), !tag.hasPrefix("animate") else { throw active }
            if tag == "style" { try checkCSS(element.stringValue ?? "") }
            for attr in element.attributes ?? [] {
                let key = (attr.localName ?? "").lowercased()
                let value = attr.stringValue ?? ""
                guard !key.hasPrefix("on"), key != "base", key != "src" else { throw active }
                if key == "href" {
                    if tag == "image" {
                        pixels += try embeddedPixels(value)
                        guard pixels <= 16_000_000 else { throw complex }
                        continue
                    }
                    guard value.first == "#", value.count > 1 else { throw active }
                    if tag == "use" { references[ObjectIdentifier(element)] = String(value.dropFirst()) }
                }
                if key == "id" { ids[value] = element }
                if key == "style" || value.contains("\\") || value.localizedCaseInsensitiveContains("url") {
                    try checkCSS(value)
                }
            }
            for child in element.children ?? [] {
                guard child.kind != .processingInstruction else { throw active }
                if let nested = child as? XMLElement { try inspect(nested, depth: depth + 1) }
            }
        }
        try inspect(root, depth: 0)
        // Count repeated local <use> subtrees including nested references
        // before rendering. Cycles and short exponential trees hit the same cap.
        if !references.isEmpty {
            var budget = 80_000
            func visit(_ element: XMLElement, depth: Int) throws {
                budget -= 1
                guard budget >= 0, depth < 80 else { throw complex }
                if let id = references[ObjectIdentifier(element)] {
                    guard let target = ids[id] else { throw active }
                    try visit(target, depth: depth + 1)
                }
                for case let nested as XMLElement in element.children ?? [] {
                    try visit(nested, depth: depth + 1)
                }
            }
            try visit(root, depth: 0)
        }
    }

    func draw(in context: CGContext) {
        // Neither the image nor the current graphics context crosses threads.
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        image.draw(in: CGRect(origin: .zero, size: size), from: .zero, operation: .sourceOver, fraction: 1)
    }
}
