import AppKit
import PDFKit

enum AutoTrimTests {
    @MainActor static func run() async throws {
        let f = try TestFiles()
        defer { f.clean() }
        let url = try f.pdf("正文与页边.pdf",pages:4,size:CGSize(width:500,height:500)) { ctx,i in
            guard i < 3 else {return}
            ctx.setFillColor(CGColor(gray:0,alpha:1))
            ctx.fill(CGRect(x:18,y:200,width:64,height:60))
            ctx.fill(CGRect(x:165+CGFloat(i)*50,y:140+CGFloat(i)*45,width:120,height:120))
        }
        let desk = Desk()
        defer {desk.cleanup()}
        desk.load([url],as:.crop)
        try await BatchTests.wait(desk)
        let saved = CGRect(x:0.25,y:0.1,width:0.65,height:0.8)
        desk.setCrop(saved,for:desk.pages[0].id)
        desk.cropAll()
        let inner = try AutoTrim.box(desk.pages[0])
        try expect(saved.contains(inner) && inner.minX > 0.30 && inner.maxX < 0.61,"已裁掉的左侧内容不应在去白边时重新出现")
        try expect(try AutoTrim.box(desk.pages[3]) == saved,"空白页保留原选框")
        desk.options.range = "3,1"
        desk.trim(all:true)
        try await BatchTests.wait(desk)
        try expect(desk.pages[0].crop == inner && desk.pages[1].crop == saved &&
                   desk.pages[2].crop.minX > 0.49 && desk.pages[3].crop == saved,"只处理页码范围中的页面")
        desk.undo()
        try expect(desk.pages.allSatisfy { $0.crop == saved },"撤销一次还原整批")
        desk.options.clipToPixels = true
        desk.options.range = "1-3"
        desk.trim(all:true,uniform:true)
        try await BatchTests.wait(desk)
        let area = desk.pages[0].crop
        try expect(desk.pages.prefix(3).allSatisfy { $0.crop == area } && desk.pages[3].crop == saved &&
                   area.minX > 0.30 && area.maxX > 0.77 && area.maxX < 0.81,"统一选框应容纳所有正文且排除外侧内容")
        let output = try desk.job().execute(to:f("同宽.pdf")) { _,_ in }
        let pages = try PDFEngine.load(output)
        let widths = try pages.map {try PDFEngine.dimensions($0).width}
        try expect(widths.count == 3 && Set(widths).count == 1,"实际输出统一尺寸且只导出选中页")
        let first = desk.pages[0].crop
        desk.options.range = "6-1"
        desk.trim(all:true)
        try await BatchTests.wait(desk)
        try expect(desk.error != nil && desk.pages[0].crop == first,"页码无效不能回退到全部页面")
        print("OK  bounded auto-trim, blanks, selected sheets, equal widths, undo and invalid range rejection")
    }
}
