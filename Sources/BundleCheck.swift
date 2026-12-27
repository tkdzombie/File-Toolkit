import AppKit
import PDFKit

/// Exercise the actual resources loaded by the installed app. The only inputs
/// are generated here. No UI, preferences, user documents or output are kept.
enum BundleCheck {
    static func run(requireOffice: Bool) throws {
        let work = try Scratch()
        defer { work.clean() }
        let source = work.url("File Toolkit 校验.pdf")
        var media = CGRect(x:0,y:0,width:500,height:300)
        guard let context = CGContext(source as CFURL,mediaBox:&media,nil) else { throw DeskError("不能创建样本。") }
        context.beginPDFPage(nil)
        let line = NSAttributedString(string:"File Toolkit 2026",attributes:[.font:NSFont.systemFont(ofSize:36)])
        context.textPosition = CGPoint(x:35,y:150)
        CTLineDraw(CTLineCreateWithAttributedString(line),context)
        context.endPDFPage()
        context.closePDF()
        var page = Sheet(source:source)
        let bitmap = try PDFEngine.preview(page,maxPixels:1600)
        guard let cg = bitmap.cgImage(forProposedRect:nil,context:nil,hints:nil),
              let data = NSBitmapImageRep(cgImage:cg).representation(using:.jpeg,properties:[.compressionFactor:0.95])
        else { throw DeskError("生成 JPG 失败。") }
        let jpeg = work.url("测试照片.jpg")
        try data.write(to:jpeg,options:.withoutOverwriting)
        let photos = try PDFEngine.load(jpeg)
        guard let photo = photos.first, try TextEngine.text([photo]).contains("2026") else {
            throw DeskError("本机 OCR 自检未通过。")
        }
        print("OK  JPG · OCR")
        let layer = try EditableContent(page)
        guard let label = layer.items.first(where:{$0.text?.contains("2026") == true}) else {
            throw DeskError("无法读取图文编辑组件。")
        }
        let edited = work.url("图文修改.pdf")
        try layer.write(.text("2027",.blue),for:label.id,to:edited)
        guard let text = PDFDocument(url:edited)?.string, text.contains("2027"), !text.contains("2026") else {
            throw DeskError("图文编辑自检未通过。")
        }
        print("OK  PDFium · PDF 原文修改 · 其他区域渲染检查")
        page.crop = CGRect(x:0.02,y:0.1,width:0.96,height:0.8)
        let job = ExportJob(pages:[page,photo],tool:.organize,options:.init(),originals:[:])
        let merged = try job.execute(to:work.url("合并.pdf")) { _,_ in }
        let book = work.url("书签.pdf")
        try Chapters.write([0:"正文",1:"照片"],from:merged,to:book)
        try LocalPDF.run(["--check",book.path],strict:true)
        guard let pdf = PDFDocument(url:book), pdf.pageCount == 2,
              let cover = pdf.page(at:0), abs(PDFEngine.visibleSize(cover).height-240) < 0.5,
              cover.string?.contains("2026") == true else { throw DeskError("裁剪或合并自检未通过。") }
        print("OK  PDF · 裁剪 · 合并 · 书签 · qpdf")
        var settings = ExportOptions()
        settings.delivery = PDFDelivery(style:PDFStyle(quality:.compact,clearProperties:true),marked:true,secure:true)
        settings.mark.numbered = true
        settings.mark.prefix = "Check-"
        settings.password = UUID().uuidString
        settings.confirmation = settings.password
        let delivery = ExportJob(pages:try PDFEngine.load(book),tool:.organize,options:settings,originals:[:])
        let privateFile = try delivery.execute(to:work.url("组合导出.pdf")) { _,_ in }
        guard let verified = PDFDocument(url:privateFile), verified.isEncrypted, verified.isLocked,
              verified.unlock(withPassword:settings.password), verified.pageCount == 2,
              verified.page(at:1)?.string?.contains("Check-2") == true,
              verified.documentAttributes?[PDFDocumentAttribute.modificationDateAttribute] == nil else {
            throw DeskError("组合导出自检未通过。")
        }
        print("OK  组合导出 · 图片质量 · 清理属性 · 页码 · 打开密码")
        if !WordConverter.hasOffice && !requireOffice { print("SKIP  Office 组件未安装"); return }
        let docs = [work.url("样例.docx"),work.url("样例.xlsx"),work.url("样例.pptx")]
        let sample = [[["文档测试","2026"]]]
        try TextEngine.writeWord(sample,to:docs[0])
        try OfficeWriter.workbook(sample,to:docs[1])
        try OfficeWriter.slides([page],to:docs[2],editable:true)
        let imported = try Imported.read(docs,in:work.url("预览"),update:{ _ in })
        guard imported.pages.count == 3 else { throw DeskError("Office 批量转换页数不符。") }
        for (index, output) in imported.pages.enumerated() {
            let text = PDFDocument(url:output.source)?.string?.filter { !$0.isWhitespace } ?? ""
            guard text.contains("2026"), index == 2 || text.contains("文档测试") else {
                throw DeskError("\(docs[index].pathExtension) 回读失败。")
            }
        }
        print("OK  \(WordConverter.engineName) · Word · Excel · PPT · 中文")
    }
}
