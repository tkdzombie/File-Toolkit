import AppKit
import PDFKit

enum PageBoardTests {
    @MainActor static func run() async throws {
        let f = try TestFiles()
        defer { f.clean() }
        let a = try f.pdf("正面.pdf", pages: 4)
        let b = try f.pdf("背面.pdf", pages: 3)
        let desk = Desk()
        defer { desk.cleanup() }
        desk.load([a,b])
        try await BatchTests.wait(desk)
        let original = desk.pages.map(\.id)
        desk.interleave(reverseBack: true)
        try expect(desk.pages.map(\.id) == [0,6,1,5,2,4,3].map { original[$0] }, "奇数页的背面逆序")
        let pdf = try desk.job().execute(to:f("交错.pdf")) { _,_ in }
        let doc = PDFDocument(url:pdf)
        try expect(doc?.pageCount == 7 && doc?.page(at:1)?.string?.contains("背面.pdf 第 3 页") == true, "交错 PDF 回读")
        desk.undo()
        try expect(desk.pages.map(\.id) == original, "交错撤销")
        desk.interleave(reverseBack: false)
        try expect(desk.pages.map(\.id) == [0,4,1,5,2,6,3].map { original[$0] }, "正序")
        desk.undo()
        print("OK  real duplex scan order and PDF text round trip")
        desk.overview = true
        desk.togglePage(2)
        desk.togglePage(4)
        try expect(desk.explicitRange == Set([2,4]), "仅勾选指定页")
        desk.moveBatch(original[2], to:6)
        try expect(desk.pages.map(\.id) == [0,1,3,5,6,2,4].map { original[$0] } && (try desk.job().pages.count) == 7, "整组移到最后，默认导出全部")
        desk.undo()
        try expect(desk.options.range == "3,5", "撤销找回勾选")
        desk.moveBatch(original[4], to:0)
        try expect(desk.pages.map(\.id) == [2,4,0,1,3,5,6].map { original[$0] }, "多页移到首页")
        desk.undo()
        desk.moveBatch(original[2],to:4)
        try expect(desk.pages.map(\.id) == original, "自身是目标，保持原顺序")
        desk.duplicateSelection()
        try expect(desk.pages.map(\.index) == [0,1,2,3,0,2,0,1,2] && Set(desk.pages.map(\.id)).count == 9, "批量复制为独立页")
        try expect(try PDFEngine.select(.duplicate,from:desk.pages) == [5,6], "只标出后续相同页面")
        desk.rotate(desk.pages[5].id)
        try expect(try PDFEngine.select(.duplicate,from:desk.pages) == [6], "横竖不同的页不算重复")
        desk.undo()
        desk.undo()
        desk.rotateSelection(steps:3)
        try expect(desk.pages.map(\.turns) == [0,0,3,0,3,0,0], "仅左转勾选的两页")
        desk.undo()
        desk.changeTool(.crop)
        try expect(!desk.overview, "更换工具恢复编辑画布")
        desk.changeTool(.organize)
        desk.delete(original.last!)
        desk.interleave(reverseBack:true)
        try expect(desk.error != nil && desk.pages.map(\.id) == Array(original.prefix(6)), "正反面错页时终止操作")
        desk.error = nil
        desk.reset()
        desk.load([a])
        try await BatchTests.wait(desk)
        desk.interleave(reverseBack:true)
        try expect(desk.pages.map(\.index) == [0,3,1,2], "单份前后两叠")
        let thin = try f.pdf("小点.pdf", pages:3) { ctx,i in
            ctx.setFillColor(CGColor(gray:0.24,alpha:1))
            ctx.fill(CGRect(x:50,y:80,width:i == 2 ? 1.3 : 1,height:3))
        }
        try expect(try PDFEngine.select(.duplicate,from:PDFEngine.load(thin)) == [1], "微小的可见差异也需要保留")
        print("OK  multi-page moves, rotations, copies, duplicate review, odd pages and bad counts")
    }
}
