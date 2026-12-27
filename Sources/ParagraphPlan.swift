import AppKit
import CoreText

struct ParagraphEdit:Equatable {
    enum Family:String,CaseIterable { case original = "原字体", sans = "黑体", serif = "宋体", mono = "等宽" }
    var text:String
    var family:Family = .original
    var ink:EditableContent.Ink = .original
    var pointSize:CGFloat?
    var bold:Bool
    var alignment:ParagraphAlignment
    var spacing:CGFloat
    var indent:CGFloat
    var tracking:CGFloat = 0

    init(_ region:ParagraphRegion) {
        text = region.text
        alignment = region.alignment
        spacing = region.leading/region.item.pointSize
        indent = region.indent
        bold = region.item.font.localizedCaseInsensitiveContains("bold")
    }
    var value:String {
        text.replacingOccurrences(of:"\r\n",with:"\n").replacingOccurrences(of:"\r",with:"\n")
            .replacingOccurrences(of:"\t",with:"    ").trimmingCharacters(in:.whitespacesAndNewlines)
    }
    func font(_ original:String,at size:CGFloat) -> NSFont {
        let requested:NSFont?
        let weight:NSFont.Weight = bold ? .bold:.regular
        switch family {
        case .original:
            requested = DocumentFont.named(original,at:size,bold:bold)
        case .sans:
            requested = NSFont(name:bold ? "PingFangSC-Semibold":"PingFangSC-Regular",size:size)
        case .serif:
            requested = NSFont(name:bold ? "STSongti-SC-Bold":"STSongti-SC-Regular",size:size)
        case .mono:
            return NSFont.monospacedSystemFont(ofSize:size,weight:weight)
        }
        if let face = requested {
            if family != .original { return face }
            let traits = face.fontDescriptor.symbolicTraits
            if traits.contains(.bold) == bold { return face }
            let adjusted = bold ? traits.union(.bold) : traits.subtracting(.bold)
            if let font = NSFont(descriptor:face.fontDescriptor.withSymbolicTraits(adjusted),size:size),
               font.fontDescriptor.symbolicTraits.contains(.bold) == bold { return font }
        }
        return NSFont.systemFont(ofSize:size,weight:weight)
    }
}

/// Shared Core Text line breaking and drawing for the proof and the exported PDF.
/// No scaling transforms are baked into the text. The resulting objects retain
/// their font sizes and can be selected and edited again.
struct ParagraphPlan {
    struct Line {
        let line:CTLine
        var origin:CGPoint
        var ink:CGRect
    }
    let lines:[Line]
    let bounds:CGRect
    let points:CGFloat
    let color:NSColor
    let fontName:String
    private init(lines:[Line],bounds:CGRect,points:CGFloat,color:NSColor,fontName:String) {
        self.lines = lines
        self.bounds = bounds
        self.points = points
        self.color = color
        self.fontName = fontName
    }
    init(region:ParagraphRegion,edit:ParagraphEdit) throws {
        let input = edit.value
        guard !input.isEmpty, input.utf16.count <= 8192, edit.text.utf16.count <= 16384,
              !input.unicodeScalars.contains(where:{ $0.value != 10 && CharacterSet.controlCharacters.contains($0) }) else {
            throw DeskError("请输入有效文字，最多 8192 个字符。")
        }
        let start = edit.pointSize ?? region.item.pointSize
        guard (3...300).contains(start), (0.82...3.1).contains(edit.spacing), (0...4.2).contains(edit.indent),
              (0...0.5).contains(edit.tracking) else { throw DeskError("请检查字号、行距和缩进。") }
        let rows = input.components(separatedBy:"\n")
        guard rows.count <= 120 else { throw DeskError("换行太多，请减少行数。") }
        let ink = edit.ink.color(for:region.item)
        func trial(_ size:CGFloat) throws -> Self? {
            try Self.fit(rows,in:region,edit:edit,points:size,color:ink)
        }
        if let plan = try trial(start) { self = plan; return }
        var lower = min(start,max(5,start*0.5)), upper = start
        guard edit.pointSize == nil, lower < upper, var best = try trial(lower) else {
            throw DeskError(edit.pointSize == nil ? "原框放不下，请删减文字或缩小行距。" : "原框放不下，请减小字号或选择自动。")
        }
        for _ in 0..<10 where upper-lower > 0.05 {
            let step = (upper+lower)/2
            if let plan = try trial(step) { lower = step; best = plan }
            else { upper = step }
        }
        self = best
    }

    private static func fit(_ rows:[String],in region:ParagraphRegion,edit:ParagraphEdit,
                            points:CGFloat,color:NSColor) throws -> Self? {
        try Task.checkCancellation()
        let font = edit.font(region.item.font,at:points)
        let latin = edit.family == .original ? region.latinFont.map { edit.font($0,at:points) } : nil
        var attributes:[NSAttributedString.Key:Any] = [.font:font,.foregroundColor:color,
                                                       .ligature:0,.paragraphStyle:NSParagraphStyle.default]
        if edit.tracking > 0 { attributes[.kern] = points*edit.tracking }
        func styled(_ text:String) -> NSAttributedString {
            guard let latin else { return NSAttributedString(string:text,attributes:attributes) }
            let result = NSMutableAttributedString(string:text,attributes:attributes)
            var offset = 0, from = 0
            for c in text {
                let length = c.utf16.count
                if ParagraphRegion.eastAsian(c) {
                    if from < offset { result.addAttribute(.font,value:latin,range:NSRange(location:from,length:offset-from)) }
                    from = offset+length
                }
                offset += length
            }
            if from < offset { result.addAttribute(.font,value:latin,range:NSRange(location:from,length:offset-from)) }
            return result
        }
        let frame = region.frame
        let lineStep = edit.spacing*points
        var lines = [Line]()
        var bounds = CGRect.null
        var number = 0
        for row in rows {
            try Task.checkCancellation()
            if row.trimmingCharacters(in:.whitespaces).isEmpty { number += 1; continue }
            let input = styled(row)
            let setter = CTTypesetterCreateWithAttributedString(input)
            var offset = 0
            while offset < input.length {
                try Task.checkCancellation()
                guard number < 120, CGFloat(number)*lineStep <= frame.height+points else { return nil }
                let indent = offset == 0 ? edit.indent*points:0
                let available = frame.width-indent
                guard available >= 1 else { return nil }
                let count = CTTypesetterSuggestLineBreak(setter,offset,Double(available))
                guard count > 0, offset+count <= input.length else { return nil }
                let fragment = (row as NSString).substring(with:NSRange(location:offset,length:count))
                    .trimmingCharacters(in:.whitespaces)
                offset += count
                if fragment.isEmpty { continue }
                let raw = CTLineCreateWithAttributedString(styled(fragment))
                let line = edit.alignment == .justified && offset < input.length
                    ? CTLineCreateJustifiedLine(raw,1,Double(available)) ?? raw : raw
                let glyph = CTLineGetBoundsWithOptions(line,.useGlyphPathBounds)
                guard !glyph.isEmpty, !glyph.isInfinite, glyph.width <= available + 0.001 else { return nil }
                let x:CGFloat
                switch edit.alignment {
                case .left,.justified:
                    x = max(frame.minX+indent-glyph.minX,min(frame.minX+indent,frame.maxX-glyph.maxX))
                case .center: x = frame.midX + indent/2 - glyph.midX
                case .right: x = frame.maxX-glyph.maxX
                }
                let y = -CGFloat(number)*lineStep
                let rect = glyph.offsetBy(dx:x,dy:y)
                if let last = lines.last, rect.maxY > last.ink.minY+0.025*points { return nil }
                bounds = bounds.union(rect)
                guard bounds.height <= frame.height else { return nil }
                lines.append(Line(line:line,origin:CGPoint(x:x,y:y),ink:rect))
                number += 1
            }
        }
        guard !lines.isEmpty else { return nil }
        let translation = min(frame.maxY-bounds.maxY,max(frame.minY-bounds.minY,frame.maxY-points*0.89))
        let positioned = bounds.offsetBy(dx:0,dy:translation)
        guard frame.insetBy(dx:-0.003,dy:-0.003).contains(positioned) else { return nil }
        for i in lines.indices {
            lines[i].origin.y += translation
            lines[i].ink = lines[i].ink.offsetBy(dx:0,dy:translation)
        }
        var name = font.displayName ?? font.fontName
        if let latin, latin.fontName != font.fontName { name += " / " + (latin.displayName ?? latin.fontName) }
        return ParagraphPlan(lines:lines,bounds:positioned,points:points,color:color,fontName:name)
    }

    func draw(in ctx:CGContext) {
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.textMatrix = .identity
        for row in lines {
            ctx.textPosition = row.origin
            CTLineDraw(row.line,ctx)
        }
    }
}
