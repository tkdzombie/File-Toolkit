import PDFKit

enum ReportTests {
    @MainActor static func workflow() async throws {
        let f=try TestFiles()
        let key="FileToolkit.review."+UUID().uuidString
        let defaults=UserDefaults(suiteName:key)!
        let desk=Desk(presetStore:defaults)
        defer { desk.cleanup(); defaults.removePersistentDomain(forName:key); f.clean() }
        let files=try ExcerptTests.annotated(f)
        try expect(Tool.search("导出批注").first == .highlights && ToolGroup.review.items.contains(.highlights),
                   "搜索和审阅入口")
        desk.receive([files],as:.highlights)
        try await BatchTests.wait(desk)
        try expect(desk.home && desk.quickResult && desk.result?.pathExtension=="docx",
                   desk.error ?? "拖入直接生成 Word 摘录")
        desk.reset()
        desk.load([files],as:.highlights)
        try await BatchTests.wait(desk)
        desk.options.excerpts.format = .xlsx
        desk.options.excerpts.filter = .noted
        desk.savePreset()
        let again=Desk(presetStore:defaults)
        defer { again.cleanup() }
        again.receive([files],as:.highlights)
        try await BatchTests.wait(again)
        try expect(again.quickResult && again.result?.pathExtension=="xlsx","保存设置后直接生成 Excel \(String(describing:again.error))")
        try again.receipt?.validate()
        let review=try Excerpt.read(desk.pages[0])
        guard let entry=review.first(where:{ $0.comment=="独立批注" }) else { throw DeskError("缺少批注") }
        let board=NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        desk.copyExcerpt(entry,to:board)
        try expect(board.string(forType:.string)=="独立批注","复制批注不附带作者")
        desk.select(1)
        board.clearContents()
        desk.copyExcerpt(entry,to:board)
        try expect(board.string(forType:.string)==nil,"切页后不拷贝旧页内容")
        print("OK  one-drop report, remembered format and filter, private pasteboard and stale page")
        let marker=PageNote(kind:.highlight,box:CGRect(x:0.08,y:0.09,width:0.12,height:0.055),color:.gold,comment:"只写入草稿")
        desk.applyNote(marker,on:desk.pages[1].id)
        desk.options.excerpts.credit=true
        desk.quickSave()
        try await BatchTests.wait(desk)
        try expect(desk.result?.pathExtension=="xlsx" && !desk.options.excerpts.credit,
                   "批注人选项仅用于本次导出 \(String(describing:desk.error))")
        try expect(desk.hasPendingEdits && desk.followups.isEmpty,
                   "保存摘录后仍要保留带标注的 PDF 草稿，不能静默放弃")
        desk.requestHome()
        try expect(desk.confirmReset && desk.pages[1].notes==[marker],"返回首页前提示尚未导出的批注")
        desk.confirmReset=false
        print("OK  exporting a report leaves the annotated PDF unsaved, one-time author option cleared")
        desk.options.range="1"
        desk.saveReviewedPDF()
        try await BatchTests.wait(desk)
        guard let saved=desk.result, let merged=PDFDocument(url:saved) else { throw DeskError(desk.error ?? "无法另存整份 PDF") }
        try expect(merged.pageCount==2 && merged.page(at:1)?.annotations.first?.contents==marker.comment &&
                   !desk.hasPendingEdits && desk.options.range=="1","保存整份 PDF 后才释放草稿保护")
        desk.dismissResult()
        try expect(desk.visibleResult == nil && desk.result == saved && !desk.hasPendingEdits,
                   "收起完整交付提示不重新标记为未保存")
        desk.changeTool(.organize)
        desk.quickSave()
        try await BatchTests.wait(desk)
        try expect(desk.hasPendingEdits && desk.visibleResult != nil,"新结果重新显示，只导出部分页面仍需提醒")
        desk.dismissResult()
        try expect(desk.visibleResult == nil && desk.hasPendingEdits, "收起部分交付后仍保护整份文档")
        print("OK  save complete annotated PDF independent of report range, protect partial PDF exports")
    }
    static func run() throws {
        let f=try TestFiles()
        defer { f.clean() }
        guard let tool=Tool(rawValue:"highlights") else { throw DeskError("没有导出重点入口") }
        let a=try ExcerptTests.annotated(f)
        let b=try ExcerptTests.hidden(f)
        let layer=try PDFEngine.load(a)
        var other=Sheet(source:b)
        other.notes=[PageNote(kind:.wave,box:.init(x:0.04,y:0.08,width:0.54,height:0.08),color:.red,comment:"报价 & 期限")]
        let pages=[other]+layer
        let values=try [a,b].map { try Data(contentsOf:$0) }
        var options=ExportOptions()
        options.grouping = .perPage
        let initial=ExportJob(pages:pages,tool:tool,options:options,originals:[:])
        try expect(!initial.producesFolder && initial.suffix=="docx" && !tool.pdfOutput,"连续多页默认合成一份 Word 摘录")
        let first=try initial.automaticDestination(in:f.root)
        try expect(first.lastPathComponent=="多层-重点.docx","摘录命名 \(first.lastPathComponent)")
        _ = try initial.execute(to:first) { _,_ in }
        try expect(ExportJob.bytes(first)>1000,"Word 摘录包含文本")
        try expect(try [a,b].map { try Data(contentsOf:$0) }==values,"摘录不动原件")
        let empty=ExportJob(pages:[layer[1]],tool:tool,options:options,originals:[:])
        let none=f("empty.docx")
        try reject("空页不能导出空白报告") { _=try empty.execute(to:none){ _,_ in } }
        try expect(!FileManager.default.fileExists(atPath:none.path),"拒绝生成空白文件")
        print("OK  one Word report from multiple documents, inferred output, no source changes, rollback with no marks")
        for format in ["txt","xlsx"] {
            guard let choice=ExcerptOptions.Format(rawValue:format) else { throw DeskError("缺少 \(format) 摘录功能") }
            options.excerpts.format=choice
            let job=ExportJob(pages:pages,tool:tool,options:options,originals:[:])
            let path=try job.automaticDestination(in:f.root)
            try expect(path.pathExtension==format,"正确的摘录扩展名")
            var steps=[Int]()
            _=try job.execute(to:path){ step,_ in steps.append(step) }
            try expect(steps==[1,2,3],"逐页报告进度 \(steps)")
            if format=="txt" {
                let text=try String(contentsOf:path,encoding:.utf8)
                try expect(text.contains("PUBLIC") && text.contains("Alpha") && text.contains("独立批注") &&
                           !text.contains("Covered") && !text.contains("隐藏内容") && !text.contains("审阅人 A"),
                           "只列出可见内容，默认不导出作者 \(text)")
            }
        }
        options.excerpts.filter = .marked
        let job=ExportJob(pages:pages,tool:tool,options:options,originals:[:])
        let filtered=try ExcerptReport(job){_,_ in}
        try expect(filtered.count==2 && filtered.sections.count==2,"筛选标注，不包括无选区的便笺")
        guard let preset=DragPreset.capture(.highlights,options) else { throw DeskError("缺少摘录预设") }
        var recalled=ExportOptions()
        preset.apply(to:&recalled)
        try expect(recalled.excerpts==options.excerpts,"下次拖入使用同样的格式和筛选")
        options.excerpts.credit=true
        try expect(DragPreset.capture(.highlights,options)==nil,"导出作者姓名需要每次选择")
        print("OK  Excel and text reports, per-page progress, filter, author privacy and safe drag presets")
    }
}
