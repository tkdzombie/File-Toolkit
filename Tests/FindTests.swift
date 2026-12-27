import AppKit
import PDFKit

enum FindTests {
    @MainActor static func run() async throws {
        let f = try TestFiles()
        defer { f.clean() }
        let url = try f.pdf("Search.pdf", pages: 3, size:CGSize(width:400,height:500)) { ctx, i in
            for (line, y) in [("ABC\(100+i)  客户资料",410),("abc\(100+i)  End",160)] {
                ctx.textPosition = CGPoint(x:30,y:y)
                CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string:line, attributes:[.font:NSFont.systemFont(ofSize:22)])),ctx)
            }
        }
        let desk = Desk()
        defer { desk.cleanup() }
        desk.load([url],as:.find)
        try await BatchTests.wait(desk)
        desk.options.range = "3,1"
        desk.find.term = "abc"
        desk.searchPages()
        try await BatchTests.wait(desk)
        let hits = desk.find.hits
        try expect(hits.count == 4 && hits[0].page == desk.pages[2].id && desk.index == 2,"按页码、导出顺序查找")
        let rect = hits[0].box
        try expect(rect.contains(CGPoint(x:0.125,y:0.16)) && rect.maxX < 0.25 && rect.height < 0.09,"定位子串而非整词 \(rect)")
        desk.nextHit(2)
        try expect(desk.index == 0, "查找跨页跳转")
        desk.nextHit(-3)
        try expect(desk.index == 0 && desk.find.cursor == 3, "向上环绕")
        desk.find.exact = true
        try expect(desk.find.hits.isEmpty,"修改选项清除结果")
        desk.searchPages()
        try await BatchTests.wait(desk)
        try expect(desk.find.hits.count == 2,"大小写精确匹配")
        desk.applyFound(.highlight,all:true)
        try expect(desk.pages.map(\.notes.count) == [1,0,1] && desk.history.count == 1,"一次批量高亮")
        let out = try desk.job().execute(to:f("highlight.pdf")) { _,_ in }
        try expect(PDFDocument(url:out)?.string?.contains("abc102") == true, "高亮保留文字层")
        desk.undo()
        try expect(desk.pages.allSatisfy(\.notes.isEmpty),"一次撤销全部")
        for kind in [NoteKind.underline,.strike,.wave] {
            desk.searchPages()
            try await BatchTests.wait(desk)
            desk.applyFound(kind,all:true)
            let marked=desk.pages.flatMap(\.notes)
            try expect(marked.count==2 && marked.allSatisfy { $0.kind==kind && $0.color==kind.defaultColor },"所有匹配项批量添加\(kind.rawValue)")
            desk.searchPages()
            try await BatchTests.wait(desk)
            try expect(desk.find.hits.count==2 && !desk.find.hits.contains(where:\.ocr),"添加标注后仍搜索原文")
            desk.undo()
        }
        desk.options.range = "1"
        desk.find.term = "客户"
        desk.searchPages()
        try await BatchTests.wait(desk)
        let cn = desk.find.hits
        try expect(cn.count == 1 && cn[0].box.midY < 0.25, "中文查询")
        desk.rotate(desk.pages[0].id)
        try expect(desk.find.hits.isEmpty, "旋转后不得使用过期选区")
        desk.searchPages()
        try await BatchTests.wait(desk)
        let turned = desk.find.hits
        try expect(turned.count == 1 && abs(turned[0].box.midX - (1 - cn[0].box.midY)) < 0.005 && abs(turned[0].box.midY - cn[0].box.midX) < 0.005, "旋转坐标")
        desk.setCrop(CGRect(x:0.1,y:0.05,width:0.45,height:0.9),for:desk.pages[0].id)
        desk.searchPages()
        try await BatchTests.wait(desk)
        try expect(desk.find.hits.isEmpty,"裁去的文字不参与搜索")
        desk.undo(); desk.undo()
        desk.options.range = "1"
        desk.find.term = "ABC100"
        desk.searchPages()
        try await BatchTests.wait(desk)
        desk.applyFound(.cover,all:true)
        let black = try desk.job().execute(to:f("covered.pdf")) { _,_ in }
        try expect(PDFDocument(url:black)?.page(at:0)?.numberOfCharacters == 0, "批量遮盖不能留原文字")
        desk.searchPages()
        try await BatchTests.wait(desk)
        try expect(desk.find.hits.isEmpty, "再次查找不会读出已遮挡字段")
        desk.undo()
        desk.searchPages()
        try await BatchTests.wait(desk)
        desk.find.replacement = "NEW"
        desk.applyFound(.rewrite,all:false)
        let changed = try desk.job().execute(to:f("replaced.pdf")) { _,_ in }
        try expect(PDFDocument(url:changed)?.page(at:0)?.numberOfCharacters == 0, "替换不能留原文字")
        let text = try TextEngine.text([Sheet(source:changed)])
        try expect(text.contains("NEW") && !text.contains("ABC100"), "可见替换内容 \(text)")
        desk.undo()
        desk.find.term = "End"
        desk.find.scan = true
        desk.searchPages()
        try await BatchTests.wait(desk)
        try expect(desk.find.hits.first?.ocr == true && desk.find.hits.first!.box.height > 0.02, "OCR 命中")
        desk.options.range = ""
        try expect(desk.find.hits.isEmpty, "换页码范围需清空结果")
        print("OK  literal substring, CJK, exact, reordered, cropped and rotated, OCR, highlight, cover, replacement, undo")
    }
}
