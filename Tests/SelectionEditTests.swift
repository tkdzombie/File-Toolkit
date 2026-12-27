import PDFKit

enum SelectionEditTests {
    @MainActor static func run() async throws {
        let f = try TestFiles()
        let d = Desk()
        defer { d.cleanup(); f.clean() }
        let pdf = try f.pdf("双份.pdf",pages:2) { c,i in
            BulkRewriteTests.stamp(c,"AB AB \(i+1)",425)
            BulkRewriteTests.stamp(c,"Untouched AB",250)
        }
        let saved = try Data(contentsOf:pdf)
        d.load([pdf],as:.organize)
        try await BatchTests.wait(d)
        d.options.range = "2,1"
        d.select(1)
        for turn in 0..<4 {
            var sheet = d.pages[1]
            sheet.turns = turn
            sheet.crop = CGRect(x:0.035,y:0.04,width:0.93,height:0.92)
            d.pages[1] = sheet
            var find = PageSearch()
            find.term = "AB"
            let hits = try find.locate(in:[sheet]){ _ in }
            guard hits.count == 3, let layer = try PageText(sheet) else { throw DeskError("没有目标字") }
            let box = hits[1].box
            let point = CGPoint(x:(box.midX-sheet.crop.minX)/sheet.crop.width,y:(box.midY-sheet.crop.minY)/sheet.crop.height)
            let wanted = layer.word(at:point)
            try expect(wanted?.text == "AB","必须先选中第二处")
            d.selection = wanted
            d.editSelection()
            try await BatchTests.wait(d)
            guard let draft = d.editText else { throw DeskError(d.error ?? "未打开选区编辑") }
            try expect(draft.value == "AB" && draft.item.text == "AB AB 2","只编辑选中的内容，保留上下文")
            try expect(draft.merged("XY") == "AB XY 2","相同字符只改第二处")
            try expect(draft.merged("new\nline") == nil && draft.merged(String(repeating:"9",count:1024)) == nil,"单行与长度上限")
            d.submitDraft(draft,text:"XY",ink:.original)
            try await BatchTests.wait(d)
            guard let current = d.current else { throw DeskError("当前页丢失") }
            try expect(d.error == nil && d.tool == .organize && d.editText == nil && d.selection == nil &&
                       d.options.range == "2,1" && d.index == 1 && d.history.count == 1 && current.id != sheet.id,
                       "原地编辑，保留工具、页码和焦点 \(d.error ?? "")")
            try expect(BulkRewriteTests.value(current.source)=="ABXY2UntouchedAB" && d.pages[0].source==pdf,
                       "转 \(turn) 圈，保留其余可选原文")
            d.undo()
            try expect(d.current?.id == sheet.id && d.history.isEmpty,"一步撤销")
            d.selection = wanted
            d.editSelection()
            try await BatchTests.wait(d)
            guard let late = d.editText else { throw DeskError("再次打开选区编辑失败") }
            d.select(0)
            d.submitDraft(late,text:"ZZ",ink:.original)
            try expect(d.busy == nil && d.history.isEmpty && d.pages[0].source == pdf,"禁止跨页提交旧弹窗")
            d.editText = nil
            d.select(1)
            d.selection = layer.all
            d.editSelection()
            try expect(d.editText == nil && d.busy == nil,"不能改写多个原文对象")
        }
        try expect(try Data(contentsOf:pdf) == saved,"保留原始文件")
        print("OK  edit one of three repeated words from preview, four rotations, grouped undo, delayed submission")
    }
}
