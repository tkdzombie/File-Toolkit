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
        try review(page,work)
        try rows(work)
        let deck=try slim(page,work)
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
        try gallery(deck:deck,book:book,work:work)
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
        let docs = [work.url("样例.docx"),work.url("样例.xlsx"),work.url("样例.pptx")]
        let sample = [[["文档测试","2026"]]]
        try TextEngine.writeWord(sample,to:docs[0])
        try OfficeWriter.workbook(sample,to:docs[1])
        try OfficeWriter.slides([page],to:docs[2],editable:true)
        try assembly(docs,in:work)
        if !WordConverter.hasOffice && !requireOffice { print("SKIP  Office 组件未安装"); return }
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

    static func assembly(_ files:[URL],in work:Scratch) throws {
        for file in files {
            let ext=file.pathExtension
            let more=work.url("第二份."+ext)
            try FileManager.default.copyItem(at:file,to:more)
            let target=work.url("合并件."+ext)
            try OfficeAssembly.merge([file,more],to:target)
            let parts=try OfficeAssembly.split(target,by:ext=="docx" ? .sections:.every(1),
                                               into:work.url("拆分-"+ext))
            let invalid=DeskError("\(ext) 拆合自检未通过。")
            guard parts.count==2 else { throw invalid }
            for piece in parts {
                let source=try OfficeSource(piece)
                let node=try source.xml(source.main)
                switch ext {
                case "docx": guard node.descendants("w:t").map(\.text).joined().contains("2026") else { throw invalid }
                case "pptx": guard node.descendants("p:sldId").count==1 else { throw invalid }
                default:
                    let split=try BookParts(piece)
                    guard split.tabs.count==1,try split.worksheet(0).descendants("c").count==2 else { throw invalid }
                }
            }
        }
        print("OK  DOCX · XLSX · PPTX 原格式合并、拆分及重新打开")
    }

    private static func review(_ input:Sheet,_ work:Scratch) throws {
        var sheet=input
        guard let span=try PageText(sheet)?.all else { throw DeskError("读取批注原文失败。") }
        var note=span.markup(.underline,crop:sheet.crop)
        note.comment="复核年份"
        sheet.notes=[note]
        let url=work.url("批注.pdf")
        try PDFEngine.export([sheet],to:url,paper:.original,margin:0,join:.separate,gap:0)
        let excerpts=try Excerpt.read(Sheet(source:url))
        guard excerpts.count==1,excerpts[0].comment==note.comment,excerpts[0].quote.contains("2026"),
              excerpts[0].title==NoteKind.underline.rawValue else { throw DeskError("批注回读不符。") }
        print("OK  文字批注 · 提取原文 · 下划线")
    }

    private static func slim(_ sheet:Sheet,_ work:Scratch) throws -> URL {
        let input=work.url("图页.pptx"),output=work.url("瘦身.pptx")
        try OfficeWriter.slides([sheet],to:input)
        let report=try OfficeSlim.write(input,to:output,options:.init(quality:.mail))
        let original=try OfficeParts(input)
        let copy=try OfficeParts(output)
        let slide="ppt/slides/slide1.xml"
        guard report.images==1,report.after<=report.before,
              try original.package.read(slide)==copy.package.read(slide),
              let image=copy.images.first,try NSImage(data:copy.package.read(image)) != nil
        else { throw DeskError("文档瘦身自检未通过。") }
        print("OK  文档瘦身 · Office 图片 · 幻灯片回读")
        return output
    }
    private static func rows(_ work:Scratch) throws {
        let before=work.url("一月.csv"),after=work.url("二月.tsv"),out=work.url("逐项核对.xlsx")
        try Data("单号,项目,数量\n001,甲,3\n001,乙,5".utf8).write(to:before,options:.withoutOverwriting)
        try Data("项目\t单号\t数量\n乙\t001\t6\n甲\t001\t3".utf8).write(to:after,options:.withoutOverwriting)
        let input=try RowBook.read([before,after])
        var options=RowOptions()
        options.mode = .compare
        options.key="单号"
        options.criteria=[.init(left:"项目",right:"项目")]
        options.compact=true
        let diff=try RowReport.make(input,input.grids.map(RowPick.init),options)
        try RowOutput.write(diff,to:out)
        let read=try RowBook.read([out])
        guard diff.same==1,diff.changed==1,let lines=read.grids.first?.lines,lines.count==2,
              (0..<6).compactMap({ lines[1].cells[$0]?.raw })==["变化","001","乙","数量","5","6"] else {
            throw DeskError("多列核对自检未通过。")
        }
        print("OK  表格汇总 · 多列核对 · XLSX 回读")
    }
    private static func gallery(deck:URL,book:URL,work:Scratch) throws {
        let documents=try Imported.read([deck,book],in:work.root,rawOffice:true) { _ in }
        var task=ExportJob(pages:documents.pages,tool:.extract,options:.init(),originals:documents.originals)
        let preview=try MediaCollection(task)
        let bad=DeskError("Office 与 PDF 混合提图自检未通过。")
        guard preview.images.map(\.source)==[deck,book],preview.images.last?.page==2 else { throw bad }
        task.media=MediaSelection(preview)
        task.media?.source=deck
        var names=[String]()
        let folder=try task.execute(to:work.root,ordered:{ names=$0 }) { _,_ in }
        let parts=try OfficeParts(deck)
        guard names.count==1,let name=parts.images.first,
              try Data(contentsOf:folder.appendingPathComponent(names[0]))==parts.package.read(name) else { throw bad }
        print("OK  混合提图 · 来源筛选 · 图片原始数据")
    }
}
