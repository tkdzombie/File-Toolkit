import AppKit
import PDFKit

enum UnicodeTests {
    static func run() throws {
        let f = try TestFiles()
        defer { f.clean() }
        let raw = try f.pdf("原件.pdf",size:CGSize(width:680,height:400)) { ctx,_ in
            ctx.textPosition = CGPoint(x:30,y:320)
            CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string:"第 1 ⻚ ⽂件夹 ⽜⽪纸袋 ⽇期 经办⼈",
                attributes:[.font:NSFont(name:"PingFangSC-Regular",size:20)!])),ctx)
        }
        let copy = try Data(contentsOf:raw)
        let page = Sheet(source:raw)
        let text = try TextEngine.text([page]).filter { !$0.isWhitespace }
        try expect(text.contains("第1页文件夹牛皮纸袋日期经办人"),"中文部首影响复制 \(text)")
        for term in ["页","文件夹","牛皮","日期","经办人"] {
            let hits = try PageSearch(term:term).locate(in:[page]) { _ in }
            try expect(hits.count == 1 && !hits[0].ocr, "兼容检索 \(term)")
        }
        let input = f("文字.txt"), output = f("文字.pdf")
        let value = "中国 文件 日期 牛皮纸袋 人口 风车 门口 龙马 页码 黄鱼 123"
        try value.write(to:input,atomically:true,encoding:.utf8)
        try TextInput.convert(input,to:output)
        let expected = value.filter { !$0.isWhitespace }
        let produced = PDFDocument(url:output)?.string?.filter { !$0.isWhitespace } ?? ""
        try expect(produced.contains(expected), "新生成的 PDF 中中文原码 \(produced)")
        var sheet = page
        sheet.notes = [PageNote(kind:.text,box:CGRect(x:0.1,y:0.6,width:0.6,height:0.15),value:"收件人文件签收日期")]
        let notes = try ExportJob(pages:[sheet],tool:.annotate,options:.init(),originals:[:]).execute(to:f("notes.pdf")){_,_ in }
        try expect(PDFDocument(url:notes)?.string?.contains("收件人文件签收日期") == true, "签注使用正确的映射")
        let mark = f("watermark.pdf")
        try PDFEffects.mark(raw,to:mark,text:"文件使用日期",opacity:0.25,tiled:false,numbered:false)
        try expect(PDFDocument(url:mark)?.string?.filter({!$0.isWhitespace}).contains("文件使用日期") == true, "水印中文原码")
        try expect(try Data(contentsOf:raw) == copy,"原件不变")
        try LocalPDF.run(["--check",output.path],strict:true)
        print("OK  radical lookalikes in native text, search, newly created PDF, notes and watermark, unchanged source")
    }
}
