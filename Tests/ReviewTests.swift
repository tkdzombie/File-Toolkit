import PDFKit

enum ReviewTests {
    @MainActor static func run() async throws {
        let f = try TestFiles()
        let desk = Desk()
        defer { desk.cleanup(); f.clean() }
        let original = try SelectionTests.sample(f)
        let before = try Data(contentsOf:original)
        desk.load([original],as:.organize)
        try await BatchTests.wait(desk)
        guard let layer = try PageText(desk.pages[0]) else { throw DeskError("找不到测试文字") }
        desk.selection = layer.all
        desk.markSelection(.highlight)
        let combined = f("highlight.pdf")
        _ = try desk.job().execute(to:combined) { _,_ in }
        guard let output = PDFDocument(url:combined),
              let page = output.page(at:0), let first = page.annotations.first
        else { throw DeskError("高亮须在其他阅读器中可选取、可移除。") }
        try expect(page.annotations.count==1 && first.type=="Highlight","多行选择仅生成一条高亮批注")
        try expect(first.quadrilateralPoints?.count==12,"三行文字各有独立范围")
        try expect(first.shouldDisplay && first.shouldPrint,"批注可见且可打印")
        try expect(try PageText(Sheet(source:combined))?.all.text==layer.all.text,"批注不改变原文")
        try expect(try Data(contentsOf:original)==before && output.page(at:1)?.annotations.isEmpty==true,"原稿和第二页保持不变")
        print("OK  one standard PDF highlight with three separate quadrilaterals, original text intact")
        try verifyGeometry(f,original)
        try verifyMarks(desk,f)
        try verifyComment(desk,f)
    }
    @MainActor static func verifyComment(_ desk:Desk,_ f:TestFiles) throws {
        let page=desk.pages[0]
        guard let word=try PageText(page)?.word(at:.init(x:0.126,y:0.12)) else { throw DeskError("缺少单词") }
        desk.selection=word
        desk.commentSelection()
        guard let draft=desk.commentDraft else { throw DeskError("未打开批注") }
        try expect(draft.quote=="Alpha" && desk.history.isEmpty && !desk.canReceive,"预览选择并阻止拖入")
        desk.commentDraft=nil
        try expect(desk.selection==word && desk.pages[0].notes.isEmpty,"取消时保留选区")
        desk.commentSelection()
        guard let fresh=desk.commentDraft else { throw DeskError("未重新打开批注") }
        try expect(desk.saveComment(draft,kind:.wave,color:.red,text:"旧值") != nil,"过期编辑器禁止提交")
        try expect(desk.saveComment(fresh,kind:.underline,color:.green,text:String(repeating:"字",count:6000)) != nil,"限制超长内容")
        try expect(desk.saveComment(fresh,kind:.underline,color:.green,text:comment)==nil,"保存评论")
        guard let note=desk.current?.notes.first else { throw DeskError("没有新标注") }
        try expect(note.kind == .underline && note.comment==comment && note.color == .green && desk.history.count==1,"保存为单次修改")
        desk.editComment(note)
        guard let editing=desk.commentDraft else { throw DeskError("未打开修改") }
        try expect(editing.item.comment==comment && desk.saveComment(editing,kind:.strike,color:.blue,text:"更正")==nil,"再次编辑")
        try expect(desk.pages[0].notes.count==1 && desk.pages[0].notes[0].id==note.id && desk.pages[0].notes[0].kind == .strike,"修改不复制批注")
        desk.undo()
        try expect(desk.pages[0].notes==[note],"撤销恢复原批注")
        desk.undo()
        try expect(desk.pages[0].notes.isEmpty,"再撤销恢复原页面")
        print("OK  create and revise a text comment, cancellation, stale draft, length validation and undo")
    }
    @MainActor static func verifyMarks(_ desk:Desk,_ f:TestFiles) throws {
        let kinds = [("下划线","Underline"),("删除线","StrikeOut"),("波浪线","Squiggly")]
        desk.undo()
        let focus = CGPoint(x:0.126,y:0.12)
        guard let word=try PageText(desk.pages[0])?.word(at:focus) else { throw DeskError("未找到测试词") }
        var sheets=[Sheet]()
        for (title,type) in kinds {
            guard let kind=NoteKind(rawValue:title), NSImage(systemSymbolName:kind.symbol,accessibilityDescription:nil) != nil
            else { throw DeskError("缺少文字标注工具 \(title)") }
            desk.selection = word
            desk.markSelection(kind)
            var sheet=desk.pages[0]
            try expect(sheet.notes.count==1 && sheet.notes.first?.kind==kind && desk.canSelectText,"添加\(title)后可继续选字")
            sheet.notes[0].comment=comment
            for _ in 0..<4 {
                sheets.append(sheet.duplicate())
                sheet.rotateClockwise()
            }
            desk.undo()
            try expect(desk.pages[0].notes.isEmpty,"撤销\(title)")
            let single=f("\(type).pdf")
            try save([sheet],single)
            let doc=try PDFEngine.openPDF(single)
            try expect(doc.page(at:0)?.annotations.first?.type==type,"\(title)保留标准类型 \(String(describing:doc.page(at:0)?.annotations.first?.type))")
        }
        try save(sheets,f("all-marks.pdf"))
        let doc=try PDFEngine.openPDF(f("all-marks.pdf"))
        try expect(doc.pageCount==12 && (0..<12).allSatisfy { i in
            guard let a=doc.page(at:i)?.annotations.first else { return false }
            return a.contents==comment && a.type==kinds[i/4].1
        },"各类文字标注随页面旋转")
        print("OK  underline, strike-out and squiggly on four rotations, undo and original selection preserved")
    }

    static func save(_ pages:[Sheet],_ file:URL) throws {
        try PDFEngine.export(pages,to:file,paper:.original,margin:0,join:.separate,gap:0)
    }
    static let comment = "核对数量 📝\n(1) /Contents，=2+2，< > & \\ /P"
    static func verifyGeometry(_ f:TestFiles,_ source:URL) throws {
        var sheet = Sheet(source:source)
        let focus = CGRect(x:0.06,y:0.08,width:0.16,height:0.08)
        sheet.notes = [.init(kind:.highlight,box:focus,color:.gold,comment:comment)]
        sheet.crop = .init(x:0.05,y:0.06,width:0.58,height:0.44)
        var pages = [Sheet]()
        for _ in 0..<4 {
            pages.append(sheet.duplicate())
            sheet.rotateClockwise()
        }
        let path=f("test rotations.pdf")
        try save(pages,path)
        let doc = try PDFEngine.openPDF(path)
        for (i,p) in pages.enumerated() {
            guard let page=doc.page(at:i), let a=page.annotations.first, let points=a.quadrilateralPoints
            else { throw DeskError("缺少旋转页的高亮范围") }
            try expect(page.annotations.count==1 && a.contents==comment,"中文、换行、表情和特殊字符原样保存 \(String(describing:a.contents))")
            let expected=CGRect(x:30,y:420,width:80,height:40)
            try expect(a.bounds.insetBy(dx:-0.001,dy:-0.001).contains(expected) &&
                       expected.insetBy(dx:-0.001,dy:-0.001).contains(a.bounds),"逆旋转坐标不变 \(i) \(a.bounds)")
            let m=page.transform(for:.cropBox)
            let rect=page.bounds(for:.cropBox).applying(m)
            let target=p.notes[0].displayBox(rect,crop:p.crop)
            let onScreen=a.bounds.applying(m)
            try expect(target.insetBy(dx:-0.01,dy:-0.01).contains(onScreen),"裁后预览与成品一致")
            try expect(points.count==4 && points.map(\.pointValue).allSatisfy {
                CGRect(origin:.zero,size:expected.size).insetBy(dx:-0.01,dy:-0.01).contains($0)
            },"PDFKit 相对坐标 \(points)")
        }
        var clipped=pages[0]
        clipped.crop=CGRect(x:0.11,y:0,width:0.5,height:0.2)
        try save([clipped],f("clipped.pdf"))
        let partial = try PDFEngine.openPDF(f("clipped.pdf"))
        let note = partial.page(at:0)?.annotations.first
        try expect(note?.bounds.minX==55 && (note?.contents ?? "").isEmpty,"有部分被裁掉的高亮不带批注文本")
        clipped.notes.append(.init(kind:.cover,box:clipped.crop))
        try save([clipped],f("private.pdf"))
        let flat = try PDFEngine.openPDF(f("private.pdf"))
        try expect(flat.page(at:0)?.annotations.isEmpty==true && flat.page(at:0)?.numberOfCharacters==0,"遮盖应清除所有可编辑批注")
        var mixed=pages[0]
        mixed.notes.append(.init(kind:.text,box:CGRect(x:0.3,y:0.22,width:0.23,height:0.1),color:.blue,value:"Checked"))
        try save([mixed],f("mixed.pdf"))
        let stamped=try PDFEngine.openPDF(f("mixed.pdf"))
        try expect(stamped.page(at:0)?.annotations.first?.contents==comment && stamped.string?.contains("Checked")==true,
                   "签注与可编辑高亮须同时保留")
        print("OK  four crop and rotation combinations, exact text comments, clipped comments, graphic signatures and opaque redaction")
    }
}
