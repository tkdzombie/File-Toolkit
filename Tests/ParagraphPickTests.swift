import AppKit
import PDFKit

enum ParagraphPickTests {
    @MainActor static func run() async throws {
        let f = try TestFiles()
        let d = Desk()
        defer { d.cleanup(); f.clean() }
        let original = try f.pdf("notice.pdf") { c,_ in ParagraphTests.sample(c,lines:ParagraphTests.english) }
        for turn in 0..<4 {
            var sheet = try PDFEngine.load(original)[0]
            sheet.turns = turn
            sheet.crop = CGRect(x:0.03,y:0.03,width:0.94,height:0.94)
            let layer = try EditableContent(sheet)
            guard let map = try PageText(sheet) else { throw DeskError("没有可选字") }
            for i in 1...3 {
                let region = try map.paragraph(around:layer.items[i],in:layer)
                try expect(region.text == ParagraphTests.english.joined(separator:" ") && region.span.boxes.count == 3,
                           "段首、中间、最后一行均可定位整段，旋转 \(turn) 行 \(i)")
            }
            for i in [0,4] {
                let part = try map.paragraph(around:layer.items[i],in:layer)
                try expect(part.text == layer.items[i].text && part.span.boxes.count == 1,"独立文字与正文分开")
            }
        }
        d.receive([original],as:.edit)
        try await BatchTests.wait(d)
        await d.inspectContent(d.pages[0])
        guard let layer = d.content?.layer else { throw DeskError("缺少图文层") }
        d.content?.selected = layer.items[2].id
        d.typesetObject(layer.items[2],layer:layer)
        try await BatchTests.wait(d)
        guard let draft = d.editText, let paragraph = draft.paragraph else { throw DeskError(d.error ?? "没有打开重排") }
        try expect(draft.value == ParagraphTests.english.joined(separator:" ") && paragraph.span.boxes.count == 3,"自动识别整段")
        var edit = ParagraphEdit(paragraph)
        edit.text = "New dates apply on Monday.\nCheck the list."
        d.submitParagraph(draft,edit:edit)
        try await BatchTests.wait(d)
        try expect(d.editText == nil && d.selection == nil && d.tool == .edit && d.content?.selection != nil &&
                   d.history.count == 1 && BulkRewriteTests.value(d.pages[0].source)=="HeadingNewdatesapplyonMonday.Checkthelist.Othernotes",
                   "从中间一行打开并修改整段，保留图文工具和焦点 \(d.editText?.issue ?? "")")
        guard let edited = d.content?.layer,let heading = edited.items.first else { throw DeskError("丢失标题") }
        d.content?.selected = heading.id
        d.typesetObject(heading,layer:edited)
        try await BatchTests.wait(d)
        guard let single = d.editText, let isolated = single.paragraph else { throw DeskError(d.error ?? "没有打开标题") }
        var style = ParagraphEdit(isolated)
        style.pointSize = 14
        style.ink = .red
        style.bold = true
        style.alignment = .center
        d.submitParagraph(single,edit:style)
        try await BatchTests.wait(d)
        guard let replaced = d.content?.layer?.items.first else { throw DeskError("没有修改的标题") }
        try expect(d.editText == nil && d.history.count == 2 && replaced.text == "Heading" &&
                   abs(replaced.pointSize-14)<0.05 && replaced.rgba.count == 4 && replaced.rgba[0] > replaced.rgba[2],
                   "单行修改字号、加粗、居中及着色 \(d.editText?.issue ?? "")")
        d.undo(); d.undo()
        try expect(d.current?.source == original,"全部撤销")
        print("OK  one click from any original row, whole paragraph on cropped and rotated pages, isolated heading styling and undo")
        let word = f("验收计划.docx"), pdf = f("验收计划.pdf")
        let message = "各位同事，明天上午请带好打印的材料清单，到一楼会议室核对每个项目的交付数量和验收记录。确认无误后请签字并保留其中一份；如需修改，请在周五前联系采购负责人。所有材料将于下周一统一归档，请在此之前确认。谢谢配合。"
        try TextEngine.writeWord([[[message]]],to:word)
        try WordConverter.convert(word,to:pdf)
        let office = try PDFEngine.load(pdf)[0]
        let objects = try EditableContent(office)
        guard let map = try PageText(office), let firstRow = objects.items.first else { throw DeskError("Word 段落没有内容") }
        let notice = try map.paragraph(around:firstRow,in:objects)
        try expect(notice.text.filter({!$0.isWhitespace}) == message && notice.span.boxes.count >= 3,
                   "真实 Word 换行不丢标点 \(notice.text) \(objects.items.compactMap(\.text))")
        var revision = ParagraphEdit(notice)
        revision.text = message.replacingOccurrences(of:"一楼",with:"三楼").replacingOccurrences(of:"周五",with:"周三")
        try objects.write(.paragraph(notice,revision),for:notice.item.id,to:f("新计划.pdf"))
        try expect(BulkRewriteTests.value(f("新计划.pdf")) == revision.text,"Office 转换文件中重排完整段落")
        print("OK  reflow a Chinese paragraph with punctuation from a converted DOCX")
        let mixed = "合同编号 AB-3752，原定于 2026 年 12 月 25 日前送达的材料，需要改为分批运输。第一批共有 15 箱文件袋，并附送两套小票打印设备。请将项目清单和签收单发送给 Team West，验收无误后录入系统。"
        try TextEngine.writeWord([[[mixed]]],to:f("交付通知.docx"))
        try WordConverter.convert(f("交付通知.docx"),to:f("交付通知.pdf"))
        let note = try PDFEngine.load(f("交付通知.pdf"))[0]
        let interleaved = try EditableContent(note)
        guard let picked = try PageText(note), let serial = interleaved.items.first(where:{$0.text?.contains("3752") == true}) else {
            throw DeskError("缺少混合文字 \(interleaved.items.compactMap(\.text))")
        }
        let group = try picked.paragraph(around:serial,in:interleaved)
        try expect(group.text.filter({!$0.isWhitespace}) == mixed.filter({!$0.isWhitespace}),"跨字体段落包含日期与英文")
        var updated = ParagraphEdit(group)
        updated.text = mixed.replacingOccurrences(of:"AB-3752",with:"BC-9025").replacingOccurrences(of:"15 箱",with:"25 箱")
        try interleaved.write(.paragraph(group,updated),for:group.item.id,to:f("变更通知.pdf"))
        try expect(BulkRewriteTests.value(f("变更通知.pdf")) == updated.text.filter({!$0.isWhitespace}),"混合数字与英文可重新选择")
        let result = try PDFEngine.load(f("变更通知.pdf"))[0]
        let again = try EditableContent(result)
        let faces = Set(again.items.filter({ $0.text != nil }).map(\.font))
        if let latin = group.latinFont {
            let available = updated.font(latin,at:12).fontName
            try expect(faces.count > 1,"应保留不同字族 \(available) \(faces)")
            if NSFont(name:latin,size:12) != nil {
                try expect(faces.contains(latin),"可用时保留原英文字体 \(faces) \(latin)")
            }
            if WordConverter.usesBundledOffice && latin == "Calibri" && NSFont(name:latin,size:12) == nil {
                try expect(faces.contains(where:{ $0.hasPrefix("Carlito") }),"完整版使用兼容字体 \(faces)")
            }
        }
        guard let revisionText = try PageText(result), let changedNumber = again.items.first(where:{ $0.text?.contains("9025") == true })
        else { throw DeskError("重新打开后仍应能定位编号") }
        let group2 = try revisionText.paragraph(around:changedNumber,in:again)
        try expect(group2.text.filter({!$0.isWhitespace}) == updated.text.filter({!$0.isWhitespace}),"连续修改可再次找到整段 \(group2.text)")
        var final = ParagraphEdit(group2)
        final.text = updated.text.replacingOccurrences(of:"West",with:"East")
        try again.write(.paragraph(group2,final),for:group2.item.id,to:f("最终通知.pdf"))
        try expect(BulkRewriteTests.value(f("最终通知.pdf")) == final.text.filter({!$0.isWhitespace}),"连续修改英文单词")
        let mismatch = try f.pdf("色彩测试.pdf") { ctx,_ in
            ParagraphTests.sample(ctx,lines:["Normal line"],extras:false)
            BulkRewriteTests.stamp(ctx,"Important",374)
        }
        let mixedStyle = try PDFEngine.load(mismatch)[0]
        let mixedObjects = try EditableContent(mixedStyle)
        let combined = try PageText(mixedStyle)!.all
        try reject("不同样式不要误合并") { _ = try mixedObjects.paragraph(combined) }
        let ledger = f("ledger.pdf")
        ContentRunTests.label(ledger)
        let cells = Sheet(source:ledger)
        let table = try EditableContent(cells)
        guard let text = try PageText(cells) else { throw DeskError("表格") }
        try reject("不合并相邻栏位") { _ = try table.paragraph(text.all) }
        let cell = try text.paragraph(around:table.items[0],in:table)
        try expect(cell.text == "文件夹" && cell.item.indices == table.items[0].indices,"表格内选单格")
        print("OK  mixed Chinese, Latin serial numbers, dates and cross-font line wrapping")
    }
}
