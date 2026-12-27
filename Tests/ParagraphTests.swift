import AppKit
import CoreText
import PDFKit

enum ParagraphTests {
    static let english = ["The original contract","has three lines here","with a final date."]
    static let chinese = ["原合同今天签订","材料文件已齐备","预计周五送达。"]
    static func sample(_ c:CGContext,lines:[String],fontName:String="Helvetica",size:CGFloat=18,
                       leading:CGFloat=26,origin:CGPoint=CGPoint(x:42,y:400),extras:Bool=true) {
        if extras { BulkRewriteTests.stamp(c,"Heading",453) }
        for (i,text) in lines.enumerated() {
            c.textPosition = CGPoint(x:origin.x,y:origin.y-CGFloat(i)*leading)
            CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string:text,attributes:[
                .font:NSFont(name:fontName,size:size)!,
                .foregroundColor:NSColor(srgbRed:0.08,green:0.2,blue:0.38,alpha:1)
            ])),c)
        }
        if extras { BulkRewriteTests.stamp(c,"Other notes",180) }
    }
    static func span(_ sheet:Sheet,_ layer:EditableContent,from first:Int,to last:Int) throws -> TextSpan {
        func point(_ box:CGRect,edge:CGFloat) -> CGPoint {
            let turn = (sheet.turns%4+4)%4
            let x = [edge,0.5,1-edge,0.5][turn]
            let y = [0.5,edge,0.5,1-edge][turn]
            return CGPoint(x:box.minX+box.width*x,y:box.minY+box.height*y)
        }
        guard let page = try PageText(sheet),
              let s = page.drag(from:point(layer.items[first].box,edge:0.001),to:point(layer.items[last].box,edge:0.999))
        else { throw DeskError("无法选择原文") }
        return s
    }
    @MainActor static func run() async throws {
        let f = try TestFiles()
        defer { f.clean() }
        let document = try f.pdf("text.pdf") { c,_ in sample(c,lines:english) }
        let original = try PDFEngine.load(document)[0]
        let layer = try EditableContent(original)
        try expect(layer.items.count == 5 && abs(layer.items[1].pointSize - 18) < 0.01 &&
                   abs(layer.items[1].baseline.y - 400) < 0.02 && abs(layer.items[1].baseline.x - 42) < 0.02,
                   "原始字号和基线")
        let scaled = try f.pdf("transformed.pdf") { c,_ in
            c.translateBy(x:11,y:17)
            c.scaleBy(x:0.8,y:0.8)
            sample(c,lines:chinese,fontName:"PingFangSC-Regular",extras:false)
        }
        let scaledPage = try PDFEngine.load(scaled)[0]
        let other = try EditableContent(scaledPage)
        try expect(other.items.count == 3 && abs(other.items[0].pointSize - 14.4) < 0.01 &&
                   abs(other.items[0].baseline.y - 337) < 0.02 && abs(other.items[0].baseline.x - 44.6) < 0.02,
                   "缩放中文段落在页面坐标内的字号和基线")
        print("OK  typographic measurements of English and transformed Chinese text")
        for turn in 0..<4 {
            var page = original
            page.crop = CGRect(x:0.06,y:0.05,width:0.91,height:0.92)
            page.turns = turn
            let layer = try EditableContent(page)
            let s = try span(page,layer,from:1,to:3)
            try expect(s.possibleParagraph,"可选择旋转后的三行段落 \(turn) \(s)")
            let paragraph = try layer.paragraph(s)
            try expect(paragraph.item.indices == layer.items[1...3].flatMap(\.indices) &&
                       paragraph.text == english.joined(separator:" ") && abs(paragraph.leading-26) < 0.01,"段落范围、自动换行、行距")
            let entire = try PageText(page)!.all
            try expect(!entire.possibleParagraph,"不混合标题和远处正文")
            try reject("分离的文字不能强制合并") { _ = try layer.paragraph(entire) }
            let wrong = TextSpan(page:s.page,text:s.text.replacingOccurrences(of:"contract",with:"invoice"),boxes:s.boxes)
            try reject("几何范围一致，文字不一致，不能修改") { _ = try layer.paragraph(wrong) }
        }
        let c = try span(scaledPage,other,from:0,to:2)
        let cc = try other.paragraph(c)
        try expect(cc.text == chinese.joined() && abs(cc.leading-20.8) < 0.05,"合并中文行间不添加空格")
        print("OK  detected aligned lines on cropped and rotated pages, precise text and positions")
        let en = try layer.paragraph(span(original,layer,from:1,to:3))
        let edit = ParagraphEdit(en)
        let normal = try ParagraphPlan(region:en,edit:edit)
        try expect(normal.lines.count == 3 && normal.points >= 17.2,"保留接近原字号的三行重排 \(normal.points) \(normal.lines.count)")
        for alignment in ParagraphAlignment.allCases {
            var next = edit
            next.text = "Check the date and the final total."
            next.alignment = alignment
            next.pointSize = 14
            next.spacing = 1.3
            next.tracking = 0.04
            next.indent = alignment == .left ? 2:0
            let plan = try ParagraphPlan(region:en,edit:next)
            try expect(plan.lines.count >= 2 && plan.points == 14 && en.frame.insetBy(dx:-0.01,dy:-0.01).contains(plan.bounds),
                       "每种对齐的字形均应在段落框内")
            try expect(abs(plan.lines[0].origin.y-plan.lines[1].origin.y-18.2) < 0.01,"行距与字号")
            if alignment == .left {
                try expect(plan.lines[0].origin.x >= en.frame.minX+27.98,"首行缩进")
            }
        }
        var wrapped = ParagraphEdit(cc)
        wrapped.text = "改好后的中文合同材料将于周二送达，请仔细核对数量。"
        let small = try ParagraphPlan(region:cc,edit:wrapped)
        try expect(small.lines.count >= 3 && small.points < 14.4 && small.points > 8 && cc.frame.insetBy(dx:-0.001,dy:-0.001).contains(small.bounds),"中文跨行缩放适配")
        wrapped.pointSize = 50
        try reject("指定大字号时不截断") { _ = try ParagraphPlan(region:cc,edit:wrapped) }
        wrapped.pointSize = nil
        for text in ["", "  ", "\u{0000}", String(repeating:"中",count:1200), String(repeating:"e",count:8300)] {
            wrapped.text = text
            try reject("无效或无法容纳的文字") { _ = try ParagraphPlan(region:cc,edit:wrapped) }
        }
        wrapped.text = "第一行\n第二行\n第三行"
        try expect(try ParagraphPlan(region:cc,edit:wrapped).lines.count == 3,"保留手动换行")
        print("OK  auto and fixed sizes, line breaks, alignment, indent, tracking and overflow")
        let snapshot = try Data(contentsOf:document)
        for turn in 0...3 {
            var page = original
            page.crop = CGRect(x:0.06,y:0.05,width:0.91,height:0.92)
            page.turns = turn
            let layer = try EditableContent(page)
            let region = try layer.paragraph(span(page,layer,from:1,to:3))
            var next = ParagraphEdit(region)
            next.text = "The revised contract includes sales tax and a new date."
            next.alignment = ParagraphAlignment.allCases[turn]
            next.ink = .blue
            next.indent = turn == 0 ? 1:0
            next.family = ParagraphEdit.Family.allCases[turn]
            next.bold = turn == 3
            let output = f("changed-\(turn).pdf")
            try layer.write(.paragraph(region,next),for:region.item.id,to:output)
            let clean = next.text.filter { !$0.isWhitespace }
            try expect(BulkRewriteTests.value(output) == "Heading"+clean+"Othernotes",
                       "中间三行重排保留前后文字 \(turn) \(BulkRewriteTests.value(output))")
            let newPage = try page.materialized(at:output)
            let reread = try EditableContent(newPage)
            try expect(reread.items.compactMap(\.text).joined().filter({ !$0.isWhitespace }).contains(clean) &&
                       reread.items.allSatisfy({ $0.text != nil }) && newPage.crop == page.crop,"旋转重排后可继续编辑")
            try reject("不能覆盖已有内容") { try layer.write(.paragraph(region,next),for:region.item.id,to:output) }
            let rejected = f("reject.pdf")
            try reject("不能修改另一行") { try layer.write(.paragraph(region,next),for:layer.items[0].id,to:rejected) }
            try expect(!FileManager.default.fileExists(atPath:rejected.path),"错误输出没有残留")
        }
        try expect(try Data(contentsOf:document) == snapshot,"原件字节不变")
        wrapped.text = "修改后的材料已备好，周四送达。"
        wrapped.bold = true
        wrapped.tracking = 0.05
        let out = f("合同更新.pdf")
        try other.write(.paragraph(cc,wrapped),for:cc.item.id,to:out)
        try expect(BulkRewriteTests.value(out)==wrapped.text,"中文矢量重排、符号与可复制性")
        print("OK  native paragraph editing, page geometry, all alignments, fonts, CJK, surrounding text and overwrite refusal")
        let d = Desk()
        defer { d.cleanup() }
        d.load([document,scaled],as:.organize)
        try await BatchTests.wait(d)
        d.options.range = "2,1"
        let first = d.pages[0]
        d.selection = try span(first,EditableContent(first),from:1,to:3)
        try expect(d.canEditSelection,"允许编辑选中的三行")
        d.editSelection()
        try await BatchTests.wait(d)
        guard let draft = d.editText, let found = draft.paragraph else { throw DeskError("未打开段落编辑") }
        try expect(!d.canReceive && draft.value == en.text,"防止弹窗期间拖放改页")
        var proposal = ParagraphEdit(found)
        proposal.text = String(repeating:"Too long ",count:100)
        d.submitParagraph(draft,edit:proposal)
        try await BatchTests.wait(d)
        try expect(d.error == nil && d.editText?.id == draft.id && d.editText?.issue != nil && d.history.isEmpty &&
                   d.current?.id == first.id && d.canCancel == false,"验证未通过时保留段落编辑器和原文件")
        proposal.text = "Revised list\nSigned on Friday"
        d.submitParagraph(draft,edit:proposal)
        for _ in 0..<300 where d.busy != nil && !d.canCancel { await Task.yield() }
        try expect(d.canCancel,"段落校验可以中止")
        d.cancel()
        try await BatchTests.wait(d)
        try expect(d.current?.id == first.id && d.editText?.id == draft.id && d.history.isEmpty,"中止后保留输入")
        d.submitParagraph(draft,edit:proposal)
        try await BatchTests.wait(d)
        try expect(d.editText == nil && d.history.count == 1 && d.index == 0 && d.tool == .organize &&
                   d.options.range == "2,1" && d.current?.id != first.id && d.pages[1].source == scaled &&
                   BulkRewriteTests.value(d.pages[0].source) == "HeadingRevisedlistSignedonFridayOthernotes",
                   "重试后整段作为一次修改 \(d.editText?.issue ?? "")")
        let changed = d.pages[0].id
        d.undo()
        try expect(d.pages[0].id == first.id && d.history.isEmpty,"整段撤销")
        d.redo()
        try expect(d.pages[0].id == changed,"重做")
        d.submitParagraph(draft,edit:proposal)
        try expect(d.busy == nil,"旧弹窗提交无效")
        print("OK  paragraph selection, error recovery, cancellation, retry, undo and redo")
    }
}
