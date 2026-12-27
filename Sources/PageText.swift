import PDFKit

/// A snapshot of one visible page. PDFKit objects never leave the worker.
/// Origins are the full rotated sheet's upper left, like PageNote.
struct TextSpan:Equatable {
    let page:UUID
    let text:String
    let boxes:[CGRect]
    var turns:Int = 0
    func markup(_ kind:NoteKind,crop:CGRect) -> PageNote {
        let regions = boxes.map { $0.insetBy(dx:-0.0004,dy:-0.0004).intersection(crop) }
        let envelope = regions.reduce(CGRect.null) { $0.union($1) }
        return PageNote(kind:kind,box:envelope,color:kind.defaultColor,turns:turns,lines:regions)
    }
}

struct PageText {
    private struct Glyph {
        let range:NSRange
        let box:CGRect
        let line:Int
        let run:Int
    }
    private let id:UUID
    private let text:NSString
    private let glyphs:[Glyph]
    let crop:CGRect
    private let size:CGSize
    private let turns:Int

    init?(_ sheet:Sheet) throws {
        guard !sheet.isPicture, sheet.notes.allSatisfy({ $0.kind.isMarkup }),
              Sheet.full.contains(sheet.crop), !sheet.crop.isEmpty else { return nil }
        let stamp = try InputSnapshot([sheet])
        let document = try PDFEngine.Documents().document(for:sheet)
        defer { withExtendedLifetime(document) {} }
        guard document.allowsCopying, !document.isLocked, sheet.index >= 0, sheet.index < document.pageCount,
              let page = document.page(at:sheet.index) else { return nil }
        if sheet.turns != 0 { page.rotation = (page.rotation + sheet.turns*90)%360 }
        let matrix = page.transform(for:.cropBox)
        let frame = page.bounds(for:.cropBox).applying(matrix)
        guard !frame.isEmpty, frame.width.isFinite, frame.height.isFinite,
              let source = page.string, !source.isEmpty, source.utf16.count <= 32_768,
              source.utf16.count == page.numberOfCharacters else { return nil }
        var result = [Glyph]()
        let output = NSMutableString()
        var separator = "", line = 0, run = 0, offset = 0
        // characterBounds(at:) can omit line separators. Ranges into the
        // page string keep the right glyph after a newline or a surrogate.
        for c in ChineseText.readable(source) {
            if offset % 64 == 0 { try Task.checkCancellation() }
            let range = NSRange(location:offset,length:c.utf16.count)
            offset += range.length
            if c.isNewline { separator = "\n"; continue }
            if c.isWhitespace { if separator != "\n" { separator += String(c) }; continue }
            let rect: CGRect? = autoreleasepool {
                page.selection(for:range)?.bounds(for:page).applying(matrix)
            }
            guard let rect, !rect.isEmpty, !rect.isInfinite, !rect.isNull else { separator = "\n"; continue }
            let box = CGRect(x:(rect.minX-frame.minX)/frame.width,y:(frame.maxY-rect.maxY)/frame.height,
                             width:rect.width/frame.width,height:rect.height/frame.height)
            guard sheet.crop.contains(box) else { separator = "\n"; continue }
            if let prev = result.last {
                if separator == "\n" { line += 1; run += 1 }
                else if !Self.adjacent(prev.box,box,frame.size) { run += 1 }
                output.append(separator)
            }
            separator = ""
            result.append(Glyph(range:.init(location:output.length,length:range.length),box:box,line:line,run:run))
            output.append(String(c))
        }
        try stamp.validate()
        guard !result.isEmpty else { return nil }
        glyphs = result
        id = sheet.id
        crop = sheet.crop
        size = frame.size
        turns = ((page.rotation/90)%4+4)%4
        text = NSString(string:output)
    }

    private static func adjacent(_ a:CGRect,_ b:CGRect,_ size:CGSize) -> Bool {
        let x = max(a.minX,b.minX)-min(a.maxX,b.maxX)
        let y = max(a.minY,b.minY)-min(a.maxY,b.maxY)
        // Don't highlight a whole empty column when selecting table cells.
        return (y <= -min(a.height,b.height)*0.5 && x*size.width < min(a.height,b.height)*size.height) ||
            (x <= -min(a.width,b.width)*0.5 && y*size.height < min(a.width,b.width)*size.width)
    }

    private func nearest(_ point:CGPoint,strict:Bool) -> Int? {
        guard point.x.isFinite, point.y.isFinite else { return nil }
        let x = crop.minX+point.x*crop.width, y = crop.minY+point.y*crop.height
        var best = CGFloat.infinity
        var candidate:Int?
        for i in glyphs.indices {
            let box = glyphs[i].box
            let dx = max(0,box.minX-x,x-box.maxX)*size.width
            let dy = max(0,box.minY-y,y-box.maxY)*size.height
            let score = dx*dx + dy*dy
            if score < best {
                if strict && score > 16 { continue }
                best = score; candidate = i
                if score == 0 { break }
            }
        }
        return candidate
    }

    private func span(_ start:Int,_ end:Int) -> TextSpan {
        let lo = min(start,end), hi = max(start,end)
        let range = NSUnionRange(glyphs[lo].range,glyphs[hi].range)
        var boxes = [glyphs[lo].box]
        for i in (lo+1)..<(hi+1) {
            if glyphs[i].run != glyphs[i-1].run { boxes.append(glyphs[i].box) }
            else { boxes[boxes.count-1] = boxes[boxes.count-1].union(glyphs[i].box) }
        }
        return TextSpan(page:id,text:text.substring(with:range),boxes:boxes,turns:turns)
    }
    var all:TextSpan { span(0,glyphs.count-1) }
    /// Never use the envelope of a multi-line annotation. It may include
    /// unselected columns, paragraphs or a covered field.
    func excerpt(_ regions:[CGRect],ink:VisibleInk) throws -> String {
        guard !regions.isEmpty else { return "" }
        let frame=regions.reduce(CGRect.null){ $0.union($1) }
        var hits=[Int]()
        var tests=0
        for (i,glyph) in glyphs.enumerated() {
            if i%128==0 { try Task.checkCancellation() }
            let box=glyph.box
            let center=CGPoint(x:box.midX,y:box.midY)
            guard frame.contains(center) else { continue }
            tests+=regions.count
            if tests>8_000_000 { return "" }
            guard regions.contains(where:{ $0.contains(center) }) else { continue }
            hits.append(i)
        }
        // When a second string sits on top of an earlier one, either can
        // account for the same visible pixels. Keep the rendered clip only.
        let byX=hits.sorted { glyphs[$0].box.minX<glyphs[$1].box.minX }
        for (index,i) in byX.enumerated() {
            let a=glyphs[i].box
            for j in byX.dropFirst(index+1) {
                let b=glyphs[j].box
                if b.minX>=a.maxX { break }
                tests+=1
                if tests>8_000_000 { return "" }
                let overlap=a.intersection(b)
                if overlap.width>=min(a.width,b.width)*0.4 &&
                    overlap.height>=min(a.height,b.height)*0.4 { return "" }
            }
        }
        var result=""
        var prior:Int?
        for i in hits {
            let glyph=glyphs[i]
            guard ink.contains(glyph.box) else { continue }
            if let p=prior {
                if p+1 != i || glyphs[p].line != glyph.line { result+="\n" }
                else {
                    let start=NSMaxRange(glyphs[p].range)
                    result+=text.substring(with:NSRange(location:start,length:glyph.range.location-start))
                }
            }
            result+=text.substring(with:glyph.range)
            prior=i
        }
        return result
    }
    func paragraph(around item:EditableContent.Item,in layer:EditableContent) throws -> ParagraphRegion {
        let point = CGPoint(x:item.box.midX,y:item.box.midY)
        let problem = DeskError("无法独立定位这一行。请用“修改文字”或手动选取完整行。")
        guard let seed = nearest(point,strict:true) else { throw problem }
        func start(_ i:Int) -> Int {
            var x = i
            while x>0 && glyphs[x-1].run == glyphs[i].run { x -= 1 }
            return x
        }
        func end(_ i:Int) -> Int {
            var x = i
            while x+1<glyphs.count && glyphs[x+1].run == glyphs[i].run { x += 1 }
            return x
        }
        var low = start(seed), high = end(seed)
        var best = try layer.paragraph(span(low,high))
        guard best.item.indices.contains(item.id) else { throw problem }
        // Stop at the first different style, non-adjacent baseline, column
        // boundary or ambiguous text object in either reading direction.
        while high+1 < glyphs.count && glyphs[high+1].line != glyphs[high].line && best.span.boxes.count < 60 {
            try Task.checkCancellation()
            let reach = end(high+1)
            guard let next = try? layer.paragraph(span(low,reach)) else { break }
            high = reach
            best = next
        }
        while low > 0 && glyphs[low-1].line != glyphs[low].line && best.span.boxes.count < 60 {
            try Task.checkCancellation()
            let reach = start(low-1)
            guard let next = try? layer.paragraph(span(reach,high)) else { break }
            low = reach
            best = next
        }
        try Task.checkCancellation()
        return best
    }
    func drag(from a:CGPoint,to b:CGPoint) -> TextSpan? {
        guard let first = nearest(a,strict:false), let last = nearest(b,strict:false) else { return nil }
        return span(first,last)
    }
    func line(at point:CGPoint) -> TextSpan? {
        guard let i = nearest(point,strict:true) else { return nil }
        var a = i, b = i
        while a>0 && glyphs[a-1].line == glyphs[i].line { a -= 1 }
        while b+1<glyphs.count && glyphs[b+1].line == glyphs[i].line { b += 1 }
        return span(a,b)
    }
    func word(at point:CGPoint) -> TextSpan? {
        guard let i = nearest(point,strict:true) else { return nil }
        let index = glyphs[i].range.location
        var a = i, b = i
        text.enumerateSubstrings(in:NSRange(location:0,length:text.length),options:[.byWords,.substringNotRequired]) { _,range,_,stop in
            guard NSMaxRange(range)>index else { return }
            stop.pointee = true
            guard NSLocationInRange(index,range) else { return }
            while a>0 && glyphs[a-1].range.location >= range.location { a -= 1 }
            while b+1<glyphs.count && glyphs[b+1].range.location < NSMaxRange(range) { b += 1 }
        }
        return span(a,b)
    }
}

extension Desk {
    var canSelectText:Bool {
        guard !home, !overview, area == nil, tool == .organize || tool == .word,
              let current, !current.isPicture else { return false }
        return current.notes.allSatisfy { $0.kind.isMarkup }
    }

    var selectedText:TextSpan? {
        guard let selection, busy == nil, canSelectText, let current, selection.page == current.id,
              !selection.text.isEmpty, !selection.boxes.isEmpty,
              selection.boxes.allSatisfy({ !$0.isEmpty && current.crop.contains($0) }) else { return nil }
        return selection
    }
    func clearSelection() {
        if selection != nil { selection = nil }
        if area != nil { area = nil }
        if areaIssue != nil { areaIssue = nil }
    }
    var selectedQuery:String? {
        guard let text = selectedText?.text, text.utf16.count <= 256,
              !text.contains(where:\.isNewline) else { return nil }
        return text
    }
    func copySelection(to board:NSPasteboard = .general) {
        guard let span = selectedText, let current else { return }
        do {
            _ = try InputSnapshot([current])
            board.clearContents()
            guard board.setString(span.text,forType:.string) else { throw DeskError("无法拷贝所选文字。") }
            toast("已拷贝所选文字")
        } catch { clearSelection(); self.error = error.localizedDescription }
    }
    func markSelection(_ kind:NoteKind) {
        guard kind.isMarkup || kind == .cover, let span = selectedText, let current else { return }
        do { _ = try InputSnapshot([current]) }
        catch { clearSelection(); self.error = error.localizedDescription; return }
        let notes:[PageNote]
        if kind.isMarkup {
            notes = [span.markup(kind,crop:current.crop)]
        } else {
            notes = span.boxes.map { PageNote(kind:.cover,box:$0.insetBy(dx:-0.003,dy:-0.003).intersection(current.crop)) }
        }
        checkpoint()
        pages[index].notes.append(contentsOf:notes)
        activeNote = notes.last?.id
        toast(kind == .cover ? "已遮盖，导出整份图像 PDF · ⌘Z 撤销" : "已添加\(kind.rawValue) · ⌘Z 撤销")
    }
}
