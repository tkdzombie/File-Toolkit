import AppKit
import PDFKit

enum PrivacyTests {
    static func run() throws {
        let f = try TestFiles()
        defer {f.clean()}
        let input = try f.pdf("登记表.pdf",size:CGSize(width:480,height:660)) { ctx,_ in
            for (text,y) in [("PRIVATE-XJ273",520),("PUBLIC DATA",285),("Invoice 5321",185)] {
                let label = NSAttributedString(string:text,attributes:[.font:NSFont.systemFont(ofSize:34)])
                ctx.textPosition = CGPoint(x:42,y:y)
                CTLineDraw(CTLineCreateWithAttributedString(label),ctx)
            }
        }
        let original = try Data(contentsOf:input)
        var page = Sheet(source:input)
        page.correction = "PRIVATE-XJ273"
        page.tableCorrection = "PRIVATE-XJ273\t000"
        page.chapter = "PRIVATE-XJ273"
        page.notes = [PageNote(kind:.cover,box:CGRect(x:0.04,y:0.09,width:0.88,height:0.19))]
        try expect(page.correction == nil && page.tableCorrection == nil,"遮盖后必须清空正文、表格校对")
        var options = ExportOptions()
        options.mark.numbered = true
        options.mark.text = "PUBLIC"
        options.scan.automatic = false
        options.scan.a4 = false
        options.scan.style = .original
        options.cutout.mode = .paper
        options.password = "Fixture-123"
        options.confirmation = options.password
        options.bookmarkSources = true
        func write(_ mode:Tool,_ pages:[Sheet],label:String? = nil) throws -> URL {
            let job = ExportJob(pages:pages,tool:mode,options:options,originals:[:])
            let url = job.producesFolder ? f.root : f((label ?? mode.rawValue)+"."+job.suffix)
            return try job.execute(to:url) {_,_ in}
        }
        let scan = try write(.searchable,[page])
        let output = PDFDocument(url:scan)!
        try expect(output.page(at:0)?.bounds(for:.mediaBox).size == CGSize(width:480,height:660),
                   "带遮盖或批注再 OCR，纸张尺寸应保持不变，实为 \(String(describing:output.page(at:0)?.bounds(for:.mediaBox).size))")
        let text = output.string?.uppercased() ?? ""
        try expect(text.contains("PUBLIC") && !text.contains("PRIVATE") && !text.contains("XJ273"),"OCR 只读遮盖后可见字")
        let next = try f.pdf("其他.pdf")
        let combined = try write(.organize,[page,Sheet(source:next)],label:"跨工具")
        try expect(PDFDocument(url:combined)?.outlineRoot == nil && PDFDocument(url:combined)?.pageCount == 2,"遮盖后不自动添加文件名书签")
        try reject("有遮盖的页面不能回到未遮盖文字编辑") { _ = try EditableContent(page) }
        for mode in [Tool.word,.photo,.organize,.split,.crop,.join,.compress,.mark,.protect,.clean,.layout,.slice,.annotate,.redact,.scan,.cards,.find,.edit] {
            try autoreleasepool {
                let file = try write(mode,[page])
                guard let doc = PDFDocument(url:file) else {throw DeskError("无法读取 \(mode.title) 导出内容")}
                if mode == .protect {try expect(doc.unlock(withPassword:options.password),"用自己设置的打开密码回读")}
                try expect(doc.pageCount > 0 && doc.outlineRoot == nil && !(doc.string ?? "").uppercased().contains("PRIVATE"),"不得还原遮盖文字、书签 \(mode.title)")
                try expect((0..<doc.pageCount).allSatisfy { doc.page(at:$0)?.annotations.isEmpty == true },"不得保留可移除遮盖框 \(mode.title)")
                try expect(try Data(contentsOf:file).range(of:Data("PRIVATE".utf8)) == nil,"原始字符残留 \(mode.title)")
            }
        }
        print("OK  OCR paper dimensions, covers retained across 18 PDF tools, bookmarks and labels excluded")
        for mode in [Tool.docx,.xlsx,.pptx,.text,.html,.csv,.markdown,.rtf] {
            try autoreleasepool {
                options.editableSlides = true
                let file = try write(mode,[page])
                let xml:String
                switch mode {
                case .docx: xml = try officePart(file,"word/document.xml")
                case .xlsx: xml = try officePart(file,"xl/worksheets/sheet1.xml")
                case .pptx: xml = try officePart(file,"ppt/slides/slide1.xml")
                default: xml = String(decoding:try Data(contentsOf:file),as:UTF8.self)
                }
                try expect(!xml.uppercased().contains("PRIVATE") && !xml.contains("XJ273") && xml.uppercased().contains("PUBLIC"),"输出只包含可见文本 \(mode.title)")
            }
        }
        for mode in [Tool.raster,.resize,.longImage,.cutout] {
            let file = try write(mode,[page])
            let cg = CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithURL(file as CFURL,nil)!,0,nil)!
            let color = NSBitmapImageRep(cgImage:cg).colorAt(x:cg.width/3,y:cg.height/6)!.usingColorSpace(.deviceRGB)!
            try expect(color.redComponent < 0.08 && color.alphaComponent > 0.9,"图片导出保留黑色遮盖的像素 \(mode.title)")
        }
        for mode in [Tool.extract,.outline,.officeFormat,.form] {
            try reject("不应使用未遮盖的原始文档 \(mode.title)") { _ = try write(mode,[page]) }
        }
        let comparison = try write(.compare,[page,Sheet(source:next)])
        let report = try String(contentsOf:comparison,encoding:.utf8)
        try expect(!report.uppercased().contains("PRIVATE") && !report.contains("XJ273"),"文字比对不应输出原始字段")
        let visual = try write(.visual,[page,Sheet(source:next)])
        try expect(PDFDocument(url:visual)?.pageCount == 1 && !(PDFDocument(url:visual)?.string ?? "").contains("PRIVATE"),"版面比对不含原始字段")
        let code = f("条码.png")
        try CodeEngine.generate("PRIVATE-XJ273",as:.qr).png.write(to:code)
        var symbol = try PDFEngine.load(code)[0]
        try expect(try CodeEngine.read(symbol).first?.value == "PRIVATE-XJ273","未覆盖条码可读取")
        symbol.notes = [PageNote(kind:.cover,box:Sheet.full)]
        try reject("条码识别不应回到遮盖前的原图") { _ = try write(.codes,[symbol]) }
        options.wordLayout = .boxes
        let docx = try write(.docx,[page],label:"定位版")
        try expect(try !officePart(docx,"word/document.xml").contains("PRIVATE"),"文本框不得还原不可见文字")
        try expect(try Data(contentsOf:input) == original,"所有格式均保留原件")
        print("OK  covered fields absent in 8 editable formats, 4 image routes and blocked source-only paths")
        print("OK  covered QR code, positioned text boxes and comparison routes")
    }
}
