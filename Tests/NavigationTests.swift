import Foundation

enum NavigationTests {
    @MainActor static func run() async throws {
        let desk = Desk()
        let f = try TestFiles()
        defer { desk.cleanup(); f.clean() }
        let file = try f.pdf("页码.pdf",pages:13)
        desk.load([file],as:.crop)
        try await BatchTests.wait(desk)
        desk.options.range = "6,3,10,11,12,4,2,8,7"
        let order = desk.options.range
        try expect(desk.jumpTo(" １２ ") && desk.index == 11,"接受全角页码")
        for bad in ["","负一","0","＋4","14","1,2","-1","0x8","2.5",String(repeating:"9",count:512)] {
            try expect(!desk.jumpTo(bad) && desk.index==11,"忽略非法跳页 \(bad.prefix(10))")
        }
        desk.turnPreview(by:1)
        desk.turnPreview(by:1)
        try expect(desk.index==12,"到末页停止")
        desk.zoomBy(1.4)
        try expect(desk.zoom == 1.4 && desk.current?.crop == Sheet.full,"缩放不裁剪")
        desk.zoomBy(99)
        try expect(desk.zoom == 12,"限制最大倍率")
        desk.zoomBy(.nan)
        try expect(desk.zoom == 12,"拒绝无效倍率")
        desk.zoomBy(0.001)
        try expect(desk.zoom==1,"恢复适应尺寸")
        desk.changeTool(.layout)
        desk.options.layout.pattern = .four
        try expect(desk.jumpTo("3") && desk.proofIndex==2 && desk.index == 6,"跳到第三张输出纸")
        try expect(!desk.jumpTo("4") && desk.index==6,"拼版上限不能用原页数")
        desk.turnPreview(by:-1)
        try expect(desk.proofIndex==1 && desk.index==11,"第二张拼版指向原第十二页")
        desk.overview = true
        try expect(desk.jumpTo("1") && desk.index==0 && desk.proofIndex==nil,"总览按源页跳转")
        desk.turnPreview(by:-1)
        try expect(desk.index==0 && desk.options.range==order && desk.history.isEmpty,"跳转不修改导出范围，不生成撤销记录")
        desk.busy = "blocked"
        try expect(!desk.jumpTo("9") && desk.index==0,"任务期间不能跳转")
        desk.busy = nil
        desk.reset()
        try expect(!desk.jumpTo("1"),"首页禁用跳转")
        print("OK  jump and zoom, full-width digits, sheet navigation, overview and range preservation")
    }
}
