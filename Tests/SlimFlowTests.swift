import PDFKit

enum SlimFlowTests {
    @MainActor static func run() async throws {
        let f=try TestFiles()
        let key="FileToolkit.slimtests."+UUID().uuidString
        let store=UserDefaults(suiteName:key)!
        let desk=Desk(presetStore:store)
        defer { desk.cleanup(); store.removePersistentDomain(forName:key); f.clean() }
        let media=try OfficeSlimTests.artwork()
        let doc=f("采购单.docx"),book=f("02.xlsx")
        try OfficeSlimTests.fixture(doc,jpg:media.jpg,png:media.png)
        try OfficeWriter.workbook([[["库存","0001"],["=字面文本","0002"]]],to:book)
        let original=try Data(contentsOf:doc)
        try expect(Tool.resolved(.compress,files:[doc,book]) == .officeSlim &&
                   Tool.resolved(.compress,files:[doc,f("a.pdf")]) == .compress &&
                   Tool.resolved(nil,files:[book]) == .word,"拖到压缩图标自动判断原格式，首页仍按默认转成 PDF")
        try expect(Tool.search("Word压缩").first == .officeSlim && Tool.officeSlim.inputTypes==["docx","xlsx","pptx"] &&
                   !Tool.officeSlim.pdfOutput && Tool.officeSlim.canRunDirectly,"文档瘦身可以拖入")
        desk.receive([doc,book],as:.officeSlim)
        try await BatchTests.wait(desk)
        guard let folder=desk.result,folder.hasDirectoryPath,let receipt=desk.receipt else { throw DeskError(desk.error ?? "缺少批量结果") }
        try expect(desk.quickResult && desk.pages.count==2 && desk.pages.map(\.source)==[doc,book] && desk.resultDetail.contains("2"),
                   "直接压缩应跳过 LibreOffice 打印预览")
        try expect(receipt.files.map(\.lastPathComponent)==["采购单-瘦身.docx","02-瘦身.xlsx"],"每份文件保留格式与顺序")
        try expect(try Data(contentsOf:receipt.files[1])==Data(contentsOf:book) &&
                   ExportJob.bytes(receipt.files[0])<original.count && Data(contentsOf:doc)==original,"保留原件和无图片文件")
        desk.adjustResult()
        try await BatchTests.wait(desk)
        try expect(desk.tool == .officeSlim && !desk.home && desk.pages.allSatisfy(\.isPDF) && desk.sourceCount==2,
                   desk.error ?? "点调整再读取排版预览")
        desk.options.slim.quality = .mail
        desk.savePreset()
        try expect(desk.presets[.officeSlim] != nil,"允许记住质量")
        desk.previewSize()
        try await BatchTests.wait(desk)
        guard let preview=desk.compressed,let sheet=preview.pages[desk.pages[0].id],
              let exact=preview.officeFiles[desk.pages[0].id] else { throw DeskError(desk.error ?? "缺少文档瘦身预览") }
        let planned=try Data(contentsOf:exact)
        try expect(try sheet.source.pathExtension=="pdf" && exact.pathExtension=="docx" &&
                   PDFEngine.openPDF(sheet.source).string?.contains("批量压缩")==true &&
                   preview.bytes==Int64(planned.count)+ExportJob.bytes(book),"显示的文件大小应是 Office 输出合计")
        desk.quickSave()
        try await BatchTests.wait(desk)
        guard let copied=desk.receipt?.files.first else { throw DeskError(desk.error ?? "无法用预览文件导出") }
        try expect(try Data(contentsOf:copied)==planned,"预览与实际输出保持一致")
        try Data("过期".utf8).write(to:exact,options:.atomic)
        try reject("缓存文件失效应停止导出") { _=try desk.job().execute(to:f.root){ _,_ in } }
        desk.options.range="1"
        try expect(desk.compressed==nil,"选项变化清除试算")
        try reject("不忽略选页") { _=try desk.job() }
        desk.options.range=""
        desk.pages[0].crop=CGRect(x:0.1,y:0.1,width:0.75,height:0.7)
        try reject("不带回原稿中已经裁掉的内容") { _=try desk.job() }
        desk.pages[0].crop=Sheet.full
        desk.options.slim.limitKB=1
        desk.quickSave()
        try await BatchTests.wait(desk)
        try expect(desk.result==nil && desk.error != nil && FileManager.default.fileExists(atPath:folder.path),"压缩未达标时不能发布半批结果")
        try expect(!FileManager.default.fileExists(atPath:f("文档瘦身 (3)").path),"批量失败不残留文件夹")
        desk.reset()
        desk.error=nil
        desk.receive([doc],as:.compress)
        try await BatchTests.wait(desk)
        guard let file=desk.result else { throw DeskError(desk.error ?? "没有套用压缩预设") }
        try expect(desk.tool == .officeSlim && desk.pages.first?.source==doc &&
                   file.pathExtension=="docx" && desk.options.slim.quality == .mail && desk.options.slim.limitKB==nil &&
                   desk.resultDetail.contains("→") && ExportJob.bytes(file)<ExportJob.bytes(receipt.files[0]),"单份原格式、设置重用与节省体积")
        desk.continueWith(.word)
        try await BatchTests.wait(desk)
        try expect(desk.result == nil && desk.tool == .word && desk.current?.wordEngine == .libreOffice &&
                   desk.current.map(desk.original) == file,"兼容排版继续转 PDF 时先预览瘦身副本")
        desk.quickSave()
        try await BatchTests.wait(desk)
        guard let pdf=desk.result,let pages=PDFDocument(url:pdf),pages.pageCount>0,let text=pages.string else {
            throw DeskError(desk.error ?? "没有转换出 PDF")
        }
        try expect(text.contains("批量压缩") && pdf.pathExtension=="pdf","内置 Office 读取瘦身副本")
        print("OK  one-drop mixed Office originals, all-or-nothing limits, deferred preview, crop guard, drag settings and reopen as PDF")
    }
}
