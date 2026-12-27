import AppKit
import PDFKit

enum SectionTests {
    @MainActor static func run() async throws {
        let f = try TestFiles()
        defer { f.clean() }
        let a = try f.pdf("项目 A.pdf",pages:8)
        let b = try f.pdf("项目 B.pdf",pages:6)
        let sheets = try PDFEngine.load(a) + PDFEngine.load(b)
        var opts = ExportOptions()
        func job(_ pages:[Sheet],_ tool:Tool = .split) -> ExportJob {
            ExportJob(pages:pages,tool:tool,options:opts,originals:[:])
        }
        opts.splitMode = .ranges
        opts.parts = "1-2，3, 1+4-6"
        let custom = job(sheets)
        try expect(custom.groups.map{$0.map(\.index)} == [[0,1],[2],[0,3,4,5],[0,1],[2],[0,3,4,5]],"自定义页组按各文件分开")
        let path = try custom.execute(to:f.root){ _,_ in }
        let output = path.appendingPathComponent("项目 A-003.pdf")
        let raw = PDFDocument(url:output)!
        try expect(raw.pageCount==4 && raw.page(at:1)?.string?.contains("第 4") == true,"跨段顺序")
        for invalid in ["0,1","-1-3","1-2,,3","1-7","2-,3","1++2,3"] {
            opts.parts = invalid
            try reject("应拦截非法分组 \(invalid)") { _ = try job(sheets).execute(to:f.root) { _,_ in } }
        }
        opts.splitMode = .equal;opts.partsCount = 3
        try expect(job(sheets).groups.map(\.count) == [3,3,2,2,2,2],"等份拆分")
        opts.splitMode = .parity
        try expect(job(sheets).groups.map{$0.map(\.index)} == [[0,2,4,6],[1,3,5,7],[0,2,4],[1,3,5]],"奇偶分本")
        opts.splitMode = .bookmarks
        try reject("没有书签不应默默导出全部") { _ = try job(sheets).execute(to:f.root) { _,_ in } }
        opts.bookmarkSources = true
        let merged = try job(sheets,.organize).execute(to:f("汇编.pdf")) { _,_ in }
        let parsed = try PDFEngine.load(merged)
        try expect(parsed.count == 14 && parsed[0].chapter == "项目 A" && parsed[8].chapter == "项目 B","合并按来源创建书签")
        try expect(job(parsed).groups.map(\.count) == [8,6],"按一级书签拆分")
        let desk = Desk()
        defer { desk.cleanup() }
        desk.load([merged],as:.outline)
        try await BatchTests.wait(desk)
        desk.setChapter("第二章 / 含 : 特殊名",on:desk.pages[3].id)
        desk.setChapter("第一章",on:desk.pages[0].id)
        let revised = try desk.job().execute(to:f("章节.pdf")) { _,_ in }
        try LocalPDF.run(["--check",revised.path],strict:true)
        let chapters = try PDFEngine.load(revised)
        try expect(chapters.compactMap(\.chapter) == ["第一章","第二章 / 含 : 特殊名","项目 B"],"顶层书签往返")
        let entries = job(chapters)
        try expect(entries.groups.map(\.count)==[3,5,6],"章节分组")
        let dir = try entries.execute(to:f.root) { _,_ in }
        let names = try FileManager.default.contentsOfDirectory(atPath:dir.path)
        try expect(names.count==3 && names.contains(where:{$0.contains("第二章")}) && !names.contains(where:{$0.contains(":")}),"导出标题生成安全文件名 \(names)")
        desk.undo()
        try expect(desk.pages[0].chapter == "项目 A","标题变更撤销")
        desk.move(desk.pages[3].id,to:6)
        let moved = try desk.job().execute(to:f("移动.pdf")) { _,_ in }
        try expect(try PDFEngine.load(moved)[6].chapter?.contains("第二章") == true,"书签跟着页面移动")
        let originalDoc = PDFDocument(url:a)!
        try expect(originalDoc.outlineRoot?.numberOfChildren ?? 0 == 0, "不得修改原件目录")
        print("OK  grouped ranges, non-contiguous selections, even split, odd/even volumes, real bookmark round-trip and safe chapter names")
        opts.clipToPixels = true
        let split = job(parsed)
        try expect(split.groups.count == 2 && split.name(split.groups[0],number:0) == "汇编-001.pdf",
                   "只保留图像时可按书签分组，但不把原书签写入导出文件名")
        let plain = try job([sheets[0],sheets[8]],.organize).execute(to:f("图像合并.pdf")) { _,_ in }
        try expect(try PDFEngine.load(plain).compactMap(\.chapter).isEmpty,"图像合并不应附加原始文件名")
        desk.options.clipToPixels = true
        desk.options.range = "1,7"
        let fresh = try desk.job().execute(to:f("新目录.pdf")) { _,_ in }
        let outline = try PDFEngine.load(fresh).compactMap(\.chapter)
        try expect(outline.count == 1 && outline.first?.contains("第二章") == true,"仅保留主动填写的书签")
        desk.setChapter("项目 A",on:desk.pages[0].id)
        let selected = try desk.job()
        try expect(try selected.chapterEntries(selected.pages)[0] == "项目 A","可以重新输入相同书签")
        print("OK  pixel-only split, merge and edited bookmarks do not inherit document titles")
    }
}
