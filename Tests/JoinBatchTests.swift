import AppKit
import PDFKit

enum JoinBatchTests {
    @MainActor static func run() async throws {
        let f = try TestFiles()
        defer { f.clean() }
        let a = try f.pdf("蓝本.pdf",pages:3)
        let b = try f.pdf("红本.pdf",pages:2)
        let desk = Desk()
        defer { desk.cleanup() }
        desk.load([a,b],as:.join)
        try await BatchTests.wait(desk)
        var job = try desk.job()
        try expect(job.groups.map(\.count) == [5],"默认仍拼成一张")
        desk.options.grouping = .perSource
        desk.options.gap = 10
        desk.options.range = "4,2,5,1,3"
        job = try desk.job()
        try expect(job.groups.map(\.count) == [2,3],"支持两份独立长页")
        let focus = desk.pages[1].id
        let proof = job.pagedPreview(focus:focus,position:nil)
        try expect(proof?.total == 2 && proof?.number == 1 && proof?.request.pages.map(\.index) == [1,0,2],"拼接预览按文件保留页序")
        desk.showProofSide(0)
        try expect(desk.current?.source == b && desk.proofIndex == 0,"切换到下一张拼接图")
        let preview = try job.pagedPreview(focus:focus,position:0)?.request.render()
        try expect(abs((preview?.size.height ?? 0)/(preview?.size.width ?? 1)-1010/360.0) < 0.01,"预览间距")
        let directory = try job.execute(to:f.root){ _,_ in }
        for (name,count) in [("红本",2),("蓝本",3)] {
            guard let pdf = PDFDocument(url:directory.appendingPathComponent(name+"-拼接.pdf")),
                  let page = pdf.page(at:0) else { throw DeskError("缺少拼接后的 PDF") }
            let text = pdf.string ?? ""
            try expect(pdf.pageCount == 1 && abs(PDFEngine.visibleSize(page).height-CGFloat(count*510-10)) < 0.1,
                       "长页尺寸或页数错误")
            try expect(text.contains(name) && !text.contains(name == "红本" ? "蓝本" : "红本"),"另一份文件的内容出现在了拼接结果中")
        }
        desk.changeTool(.longImage)
        desk.options.grouping = .perSource
        desk.options.join = .horizontal
        desk.options.gap = 0
        desk.options.format = .png
        desk.options.pixels = 1200
        job = try desk.job()
        let folder = try job.execute(to:f.root){ _,_ in }
        for (name,count) in [("红本",2),("蓝本",3)] {
            let file = folder.appendingPathComponent(name+"-长图.png")
            let size = try PDFEngine.dimensions(.init(source:file))
            try expect(size.height == 1200 && size.width == CGFloat(count * 864),"各自横向长图尺寸错误")
        }
        print("OK  grouped PDF joins and long PNGs, ordered ranges, navigation and matching geometry")
        var options = desk.options
        options.paper = .a4
        options.margin = 32
        options.bookmarkSources = true
        for mode in [Tool.join,.longImage,.organize] {
            guard let preset = DragPreset.capture(mode,options) else { throw DeskError("未能记住拼接设置") }
            var restored = ExportOptions()
            preset.apply(to:&restored)
            try expect(restored.grouping == .perSource && restored.paper == .a4 && restored.margin == 32, "下次拖入需要复用分组和纸面")
            if mode == .organize { try expect(restored.bookmarkSources,"复用文件名书签开关") }
            else { try expect(restored.join == .horizontal,"下次拖入需要复用方向") }
        }
        print("OK  paper, margins, grouping, direction and bookmark presets")
    }
}
