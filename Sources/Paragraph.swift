import Foundation

extension TextSpan {
    /// A quick geometry check before offering paragraph editing. The actual
    /// edit requires a second match against the original text operators.
    var possibleParagraph:Bool {
        guard (2...60).contains(boxes.count), text.utf16.count <= 8192,
              text.split(whereSeparator:\.isNewline).count == boxes.count else { return false }
        func stacked(_ first:CGRect,_ second:CGRect) -> Bool {
            let distance = abs(first.midY-second.midY)
            let height = max(first.height,second.height)
            return distance >= 0.48*height && distance <= 3.2*height &&
                min(first.maxX,second.maxX) > max(first.minX,second.minX)
        }
        func flipped(_ frame:CGRect) -> CGRect {
            CGRect(x:frame.minY,y:frame.minX,width:frame.height,height:frame.width)
        }
        return zip(boxes,boxes.dropFirst()).allSatisfy(stacked) ||
            zip(boxes,boxes.dropFirst()).allSatisfy { stacked(flipped($0),flipped($1)) }
    }
}

enum ParagraphAlignment:String,CaseIterable {
    case left = "左对齐", center = "居中", right = "右对齐", justified = "两端对齐"
}

struct ParagraphRegion:Equatable {
    typealias Item = EditableContent.Item
    let span:TextSpan
    let item:Item
    let text:String
    let leading:CGFloat
    let alignment:ParagraphAlignment
    let indent:CGFloat
    var frame:CGRect { item.sourceBox }

    /// Only join ordinary horizontal lines in a single column. A rotated
    /// page is fine; its text is measured in the original PDF coordinate space.
    init(span:TextSpan,items:[Item],crop:CGRect,viewport:CGRect,normalized:(CGRect)->CGRect) throws {
        let mismatch = DeskError("请选择同一段内连续、同样式的完整文字行。也可以双击选词单独修改。")
        guard span.possibleParagraph else { throw mismatch }
        var selected = [Item]()
        let rows = span.text.split(whereSeparator:\.isNewline)
        for (box, row) in zip(span.boxes,rows) {
            try Task.checkCancellation()
            let target = CGRect(x:(box.minX-crop.minX)/crop.width,y:(box.minY-crop.minY)/crop.height,
                                width:box.width/crop.width,height:box.height/crop.height)
            let matches = items.filter { item in
                guard item.text != nil, abs(item.angle) < 0.001 else { return false }
                let overlap = item.box.intersection(target)
                return !overlap.isEmpty && overlap.width >= min(target.width,item.box.width)*0.78 &&
                    overlap.height >= min(target.height,item.box.height)*0.65
            }
            guard matches.count == 1, let item = matches.first, let text = item.text,
                  text.filter({ !$0.isWhitespace }) == String(row).filter({ !$0.isWhitespace }) else { throw mismatch }
            selected.append(item)
        }
        guard let first = selected.first, let last = selected.last, selected.count > 1 else { throw mismatch }
        let em = first.pointSize
        let leading = (first.baseline.y-last.baseline.y)/CGFloat(selected.count-1)
        guard (3...300).contains(em), (0.82...3.1).contains(leading/em) else { throw mismatch }
        let ids = selected.flatMap(\.indices)
        guard ids.count <= 512, zip(ids,ids.dropFirst()).allSatisfy({ $1 == $0+1 }) else { throw mismatch }
        for (i,line) in selected.enumerated() {
            guard line.font == first.font, line.rgba == first.rgba,
                  abs(line.pointSize-em) <= max(0.25,em*0.025),
                  abs(line.baseline.y-first.baseline.y+CGFloat(i)*leading) <= em*0.16,
                  abs(line.sourceBox.minX-line.baseline.x) <= em*0.8,
                  line.sourceBox.minY >= line.baseline.y-em*0.5,
                  line.sourceBox.maxY <= line.baseline.y+em*1.3 else { throw mismatch }
        }
        let sameX = selected[1].baseline.x
        let offset = first.baseline.x-sameX
        let align:ParagraphAlignment
        if selected.dropFirst().allSatisfy({ abs($0.baseline.x-sameX) < em*0.23 }) &&
            offset >= -0.23*em && offset <= 4.1*em {
            align = .left
        } else if selected.allSatisfy({ abs($0.sourceBox.midX-first.sourceBox.midX) < em*0.27 }) {
            align = .center
        } else if selected.allSatisfy({ abs($0.sourceBox.maxX-first.sourceBox.maxX) < em*0.31 }) {
            align = .right
        } else { throw mismatch }
        let visible = selected.reduce(CGRect.null) { $0.union($1.sourceBox) }
        let x = min(visible.minX,selected.map(\.baseline.x).min() ?? visible.minX)
        let bottom = min(last.baseline.y-em*0.28,visible.minY)
        let expanded = CGRect(x:x,y:bottom,width:visible.maxX-x+em*0.08,
                              height:max(first.baseline.y+em*0.89,visible.maxY)-bottom).intersection(viewport)
        guard expanded.width >= 0.55*em, expanded.height >= 1.4*em else { throw mismatch }
        let active = Set(ids)
        guard !items.contains(where:{ !active.contains($0.id) && $0.sourceBox.intersects(expanded) }) else {
            throw DeskError("选区内有其他图文，请缩小选择范围。")
        }
        self.span = span
        self.leading = leading
        alignment = align
        indent = align == .left && offset > em*0.23 ? offset/em:0
        text = Self.join(rows.map(String.init))
        item = Item(id:first.id,indices:ids,sourceBox:expanded,text:text,box:normalized(expanded),
                    movable:false,font:first.font,rgba:first.rgba,angle:0,
                    pointSize:em,baseline:first.baseline)
    }
    private static func join(_ lines:[String]) -> String {
        func eastAsian(_ c:Character) -> Bool {
            c.unicodeScalars.contains { scalar in
                switch scalar.value {
                case 0x2E80...0x9FFF,0xF900...0xFAFF,0xFF01...0xFF60,0x20000...0x323AF: return true
                default:return false
                }
            }
        }
        var result = ""
        for row in lines {
            let next = row.trimmingCharacters(in:.whitespaces)
            if let a = result.last, let b = next.first, !eastAsian(a), !eastAsian(b),
               !"-‐/".contains(a), !",.!?)".contains(b) { result += " " }
            result += next
        }
        return result
    }
}
