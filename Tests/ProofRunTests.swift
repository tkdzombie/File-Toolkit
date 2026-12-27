import AppKit

enum ProofRunTests {
    @MainActor static func run() async throws {
        let f = try TestFiles()
        defer { f.clean() }
        let pdf = try f.pdf("校样.pdf",pages:5)
        let desk = Desk()
        defer { desk.cleanup() }
        desk.load([pdf],as:.text)
        try await BatchTests.wait(desk)
        desk.options.range = "4,1,3"
        desk.select(3)
        desk.proofread()
        try await BatchTests.wait(desk)
        guard let initial = desk.proof else { throw DeskError(desk.error ?? "第一页未出现") }
        try expect(desk.adjacentProof(1) == 0 && desk.adjacentProof(-1) == nil,"严格跟随导出页序")
        desk.applyProof(initial,value:"第一份校对",advance:1)
        try expect(!desk.canReceive,"切换校对时不允许外部追加文件")
        desk.proof = nil
        desk.openPendingProof()
        try await BatchTests.wait(desk)
        guard let middle = desk.proof else {throw DeskError("没有第二页校对")}
        try expect(desk.index == 0 && desk.pages[3].correction == "第一份校对" && middle.id != initial.id,
                   "完成当前页再校对下一页")
        try expect(desk.adjacentProof(-1) == 3 && desk.adjacentProof(1) == 2,"双向跳转")
        desk.applyProof(middle,value:middle.recognized,advance:1)
        desk.proof = nil
        desk.openPendingProof()
        try await BatchTests.wait(desk)
        guard let last = desk.proof else { throw DeskError("下一页校对没有继续") }
        try expect(desk.index == 2 && desk.adjacentProof(1) == nil && desk.pages[0].correction == middle.recognized,
                   "已确认的 OCR 结果应复用，末页不循环")
        desk.applyProof(last,value:"末页校对",advance:-1)
        desk.proof = nil
        desk.openPendingProof()
        try await BatchTests.wait(desk)
        try expect(desk.proof?.previous == middle.recognized && desk.index == 0,"上一页要恢复之前确认的内容")
        desk.proof = nil
        desk.openPendingProof()
        try expect(desk.busy == nil && desk.index == 0 && desk.canReceive,"取消当前页不再自动切换")
        let url = try desk.job().execute(to:f("结果.txt")){ _,_ in }
        let text = try String(contentsOf:url,encoding:.utf8)
        try expect(text.hasPrefix("第一份校对") && text.hasSuffix("末页校对") && text.contains(middle.recognized),
                   "连续校对和最终导出顺序一致")
        desk.undo()
        try expect(desk.pages[2].correction == nil && desk.pages[0].correction != nil,"只撤销一页")
        desk.redo()
        try expect(desk.pages[2].correction == "末页校对","局部重做")
        desk.options.range = "2-"
        try expect(desk.adjacentProof(1) == nil && desk.adjacentProof(-1) == nil,"无效范围不猜测下一页")
        print("OK  multi-page proof in export order, confirm, back, cancel, undo and output")
    }
}
