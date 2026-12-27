import AppKit
import PDFKit

enum SelectionTests {
    static func sample(_ f:TestFiles) throws -> URL {
        try f.pdf("Selection.pdf",pages:2,size:.init(width:500,height:500)) { ctx,i in
            for (text,y) in [("Alpha Bravo \(i+1)",435),("材料清单",300),("Outside crop",80)] {
                ctx.textPosition = CGPoint(x:40,y:y)
                CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string:text,
                    attributes:[.font:NSFont.monospacedSystemFont(ofSize:20,weight:.regular)])),ctx)
            }
        }
    }
    static func extract() throws {
        let f = try TestFiles()
        defer { f.clean() }
        let pdf = try sample(f)
        let page = Sheet(source:pdf)
        guard let layer = try PageText(page) else { throw DeskError("找不到 PDF 的文字") }
        let word = layer.word(at:.init(x:0.126,y:0.12))
        try expect(word?.text == "Alpha" && word?.boxes.count == 1,"双击单词")
        let left = CGPoint(x:0.080,y:0.12),right = CGPoint(x:0.198,y:0.12)
        try expect(layer.drag(from:left,to:right)?.text == "Alpha","向右选择")
        try expect(layer.drag(from:right,to:left)?.text == "Alpha","从末尾反选")
        try expect(layer.line(at:right)?.text == "Alpha Bravo 1","三击整行")
        let all = layer.all
        try expect(all.text == "Alpha Bravo 1\n材料清单\nOutside crop" && all.boxes.count == 3,"整页选取保持换行 \(all.text.debugDescription)")
        try expect(layer.word(at:.init(x:0.98,y:0.52)) == nil && layer.line(at:CGPoint(x:CGFloat.nan,y:0.4)) == nil,"空白和无效位置")
        print("OK  native word, line, forward/backward drag and select-all")
        var cropped = page
        cropped.crop = CGRect(x:0.04,y:0.05,width:0.76,height:0.5)
        var pt = CGPoint(x:0.126,y:0.12)
        for turn in 0...3 {
            let crop = cropped.crop
            guard let layer = try PageText(cropped) else { throw DeskError("不能选择旋转页") }
            let hit = CGPoint(x:(pt.x-crop.minX)/crop.width,y:(pt.y-crop.minY)/crop.height)
            try expect(layer.word(at:hit)?.text == "Alpha","选取旋转 \(turn) 圈、裁过的单词")
            try expect(layer.all.text == "Alpha Bravo 1\n材料清单" && layer.all.boxes.allSatisfy(crop.contains),"只提取裁剪内文字 \(layer.all.text.debugDescription)")
            try expect(!layer.drag(from:.zero,to:.init(x:1,y:1))!.text.contains("Outside"),"拖选不能取回已裁内容")
            pt = CGPoint(x:1-pt.y,y:pt.x)
            cropped.rotateClockwise()
        }
        cropped.notes = [PageNote(kind:.highlight,box:Sheet.full)]
        try expect(try PageText(cropped) != nil,"高亮仍可选")
        for kind in [NoteKind.cover,.rewrite,.stamp] {
            cropped.notes.append(PageNote(kind:kind,box:Sheet.full))
            try expect(try PageText(cropped) == nil,"不复制覆盖下文字")
            cropped.notes.removeLast()
        }
        var leftOnly = page
        leftOnly.crop = CGRect(x:0,y:0,width:0.22,height:0.22)
        try expect(try PageText(leftOnly)?.all.text == "Alpha","跨裁剪线的同一行只复制完整文字")
        let blank = try f.pdf("blank.pdf") { _,_ in }
        try expect(try PageText(Sheet(source:blank)) == nil,"空白页无选区")
        print("OK  four orientations, cropped lines, partially visible glyphs and covered text")
    }
}

extension SelectionTests {
    @MainActor static func workflow() async throws {
        let f = try TestFiles()
        let pdf = try sample(f)
        let desk = Desk()
        let pb = NSPasteboard.withUniqueName()
        defer { desk.cleanup(); pb.releaseGlobally(); f.clean() }
        let saved = try Data(contentsOf:pdf)
        desk.load([pdf],as:.organize)
        try await BatchTests.wait(desk)
        guard let layer = try PageText(desk.pages[0]),
              let word = layer.word(at:.init(x:0.126,y:0.12)) else { throw DeskError("打开测试页失败") }
        desk.selection = word
        desk.copySelection(to:pb)
        try expect(pb.string(forType:.string) == "Alpha" &&
                   pb.availableType(from:[.fileURL,.pdf,.html,.rtf,.png]) == nil,"只拷贝纯文字")
        desk.selection = layer.all
        desk.markSelection(.highlight)
        try expect(desk.history.count == 1 && desk.pages[0].notes.count == 1 &&
                   desk.pages[0].notes[0].regions.count == 3 && desk.pages[1].notes.isEmpty &&
                   desk.selection == nil,"多行高亮应为一步，退出选区")
        desk.undo()
        try expect(desk.pages[0].notes.isEmpty && desk.history.isEmpty,"撤销高亮")
        desk.selection = word
        desk.markSelection(.cover)
        try expect(desk.pages[0].covered,"遮盖")
        let cover = f("covered.pdf")
        try PDFEngine.export(desk.pages,to:cover,paper:.original,margin:0,join:.separate,gap:0)
        let output = PDFDocument(url:cover)
        try expect(output?.pageCount == 2 && output?.string?.contains("Alpha") != true &&
                   desk.pages[1].notes.isEmpty,"遮盖后生成整份图像副本，其他页不添加遮盖")
        desk.undo()
        desk.selection = word
        desk.select(1)
        try expect(desk.selection == nil,"翻页清除")
        desk.selection = word
        desk.markSelection(.cover)
        try expect(!desk.pages[1].covered,"延迟回调不可修改其他页")
        desk.select(0)
        desk.selection = word
        desk.overview = true
        try expect(desk.selection == nil,"总览清除")
        desk.overview = false
        desk.selection = word
        desk.openSearch()
        try await BatchTests.wait(desk)
        try expect(desk.tool == .find && desk.selection == nil && desk.find.needle == "Alpha" && desk.find.hits.count == 2,"从选区查找全篇")
        desk.changeTool(.organize)
        desk.selection = layer.all
        desk.rotate(desk.pages[0].id)
        try expect(desk.selection == nil,"修改页面清除")
        desk.undo()
        try expect(try Data(contentsOf:pdf) == saved,"不覆盖原件")
        desk.selection = layer.all
        try FileManager.default.moveItem(at:pdf,to:f("moved.pdf"))
        desk.copySelection(to:pb)
        try expect(pb.string(forType:.string) == "Alpha" && desk.error != nil,"异常时保留剪贴板")
        print("OK  private pasteboard, grouped marks, undo, redaction, search, stale selection and moved source")
    }
}
