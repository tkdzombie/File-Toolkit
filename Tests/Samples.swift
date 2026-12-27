import AppKit
import CoreText
import PDFKit

/// Fresh, synthetic acceptance samples for independent readers and manual UI runs.
enum Samples {
    static func run() async throws {
        guard ProcessInfo.processInfo.environment["TOOLKIT_SAMPLES"] == "1" else { return }
        let fm = FileManager.default
        let build = URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent(".build", isDirectory: true)
        let directory = build.appendingPathComponent("qa-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        func file(_ name: String) -> URL { directory.appendingPathComponent(name) }
        let sourceFiles = try TestFiles()
        defer { sourceFiles.clean() }
        try OfficeSlimTests.exportProofs(in:directory)
        try AssetTests.exportProofs(in:directory)
        try AssemblyTests.exportProofs(in:directory)
        try SlideAssemblyTests.exportProofs(in:directory)
        try BookAssemblyTests.exportProofs(in:directory)
        try RowOutputTests.exportProofs(in:directory)
        let reviewInput = try SelectionTests.sample(sourceFiles)
        var reviewed = Sheet(source:reviewInput)
        reviewed.crop = CGRect(x:0.02,y:0.03,width:0.87,height:0.88)
        let annotations:[(NoteKind,CGRect)] = [
            (.highlight, CGRect(x:0.08,y:0.09,width:0.12,height:0.055)),
            (.underline, CGRect(x:0.225,y:0.09,width:0.12,height:0.055)),
            (.strike, CGRect(x:0.08,y:0.36,width:0.16,height:0.055)),
            (.wave, CGRect(x:0.08,y:0.80,width:0.29,height:0.055))]
        reviewed.notes = annotations.map { kind,box in
            PageNote(kind:kind,box:box,color:kind.defaultColor,comment:ReviewTests.comment)
        }
        var reviewedPages=[Sheet]()
        for _ in 0..<4 {
            reviewedPages.append(reviewed.duplicate())
            reviewed.rotateClockwise()
        }
        try ReviewTests.save(reviewedPages,file("review.pdf"))
        try ReviewTests.save(reviewedPages.map(\.basePage),file("review-base.pdf"))
        reviewed.notes.append(.init(kind:.cover,box:annotations[0].1))
        try ReviewTests.save([reviewed],file("review-flat.pdf"))
        let reader=try ExcerptTests.annotated(sourceFiles)
        try fm.copyItem(at:reader,to:file("reader.pdf"))
        var excerptPages=try PDFEngine.load(file("reader.pdf"))
        guard let sticky=try Excerpt.read(excerptPages[0]).first(where:{$0.title=="便笺"})?.target else { throw DeskError("测试便笺缺失") }
        let updated=try sticky.apply(to:excerptPages,at:0,text:"第二轮\n修改 🖇",file:file("revised.pdf"))
        guard let highlight=try Excerpt.read(updated[0]).first(where:{$0.marked})?.target else { throw DeskError("测试高亮缺失") }
        _=try highlight.apply(to:updated,at:0,text:nil,file:file("removed.pdf"))
        var secret=Sheet(source:try ExcerptTests.hidden(sourceFiles))
        secret.notes=[PageNote(kind:.wave,box:.init(x:0.04,y:0.08,width:0.54,height:0.08),color:.red,comment:"报价 & 期限")]
        excerptPages.append(secret)
        var optionsReport=ExportOptions()
        for kind in ExcerptOptions.Format.allCases {
            optionsReport.excerpts.format=kind
            optionsReport.excerpts.credit = kind == .xlsx
            optionsReport.excerpts.pictures = kind == .docx
            let job=ExportJob(pages:excerptPages,tool:.highlights,options:optionsReport,originals:[:])
            _=try job.execute(to:file("excerpts."+kind.rawValue)){ _,_ in }
        }
        var graphic=Sheet(source:try PictureTests.sample(sourceFiles("背景.png")).source)
        graphic.notes=[PageNote(kind:.highlight,box:CGRect(x:0.25,y:0.25,width:0.5,height:0.4),color:.gold)]
        let proof=ExportJob(pages:[graphic],tool:.highlights,options:.init(),originals:[:])
        _=try proof.execute(to:file("picture-note.docx")){ _,_ in }
        let originalArt = try IllustrationTests.sample(sourceFiles)
        try fm.copyItem(at:originalArt,to:file("art.pdf"))
        let embedded = try EditableContent(PDFEngine.load(originalArt)[0])
        guard let selectedDrawing = embedded.items.first(where:{ $0.image != nil }) else { throw DeskError("图像样本缺失") }
        let adjusted = PictureEdit(crop:CGRect(x:0,y:0,width:1,height:0.5),flipX:true,opacity:0.6)
        try embedded.write(.illustration(adjusted),for:selectedDrawing.id,to:file("art-trimmed.pdf"))
        let prose = try sourceFiles.pdf("paragraph.pdf",size:CGSize(width:400,height:500)) { ctx,_ in
            ParagraphTests.sample(ctx,lines:["采购材料已全部到齐，请查收。","如需调整数量，请在周五前与我","们联系。签字后请留存本页。"],fontName:"PingFangSC-Regular")
        }
        try fm.copyItem(at:prose,to:file("paragraph.pdf"))
        let sheet = try PDFEngine.load(prose)[0]
        let layer = try EditableContent(sheet)
        let region = try layer.paragraph(ParagraphTests.span(sheet,layer,from:1,to:3))
        var change = ParagraphEdit(region)
        change.text = "采购材料将于周四送达。请当场核对数量，在清单上签字后留存本页。"
        change.indent = 2
        change.spacing = 1.35
        change.ink = .blue
        try layer.write(.paragraph(region,change),for:region.item.id,to:file("reflow.pdf"))
        let sizes = try SizeSplitTests.sample(sourceFiles,name:"capacity.pdf")
        try fm.copyItem(at:sizes,to:file("capacity.pdf"))
        var limited = ExportOptions()
        limited.splitMode = .bytes
        limited.splitLimitKB = 100
        let cut = ExportJob(pages:try PDFEngine.load(file("capacity.pdf")),tool:.split,options:limited,originals:[:])
        _ = try cut.execute(to:directory) { _,_ in }
        let strip = try ScrollPagesTests.specimen(file("scroll.png"))
        for angle in 0...3 {
            var photo = strip
            photo.turns = angle
            _ = try ScrollPages.write(photo,paper:.a4,margin:18,to:file("scroll-\(angle).pdf"))
        }
        let (_,converted) = try NativeOfficeTests.create(sourceFiles)
        for ext in ["docx","xlsx","pptx"] {
            try fm.copyItem(at:converted.appendingPathComponent("测试." + ext),to:file("native." + ext))
        }
        for ext in ["odt","ods","odp"] {
            try fm.copyItem(at:sourceFiles("测试." + ext),to:file("input." + ext))
        }
        let input = file("材料.pdf")
        materials(input)
        let pages = try PDFEngine.load(input)
        let editor = try EditableContent(pages[0])
        guard let title = editor.items.first(where:{$0.text == "材料清单"}),
              let cell = editor.items.first(where:{$0.text == "文件夹"}) else {
            throw DeskError("编辑测试样本缺少标题或单元格")
        }
        try editor.write(.text("采购明细",.original),for:title.id,to:file("native-title.pdf"))
        try editor.write(.text("档案袋",.blue),for:cell.id,to:file("native-cell.pdf"))
        let paste = file("native-picture.pdf")
        try ContentEditingTests.sample(paste)
        try PlacementTests.export(paste,into:directory)
        let withImage = try EditableContent(Sheet(source:paste))
        guard let logo = withImage.items.first(where:{$0.text == nil}) else { throw DeskError("未找到编辑用图像") }
        try withImage.write(.transform(dx:-50/520.0,dy:18/390.0,scale:1,turns:0),for:logo.id,to:file("native-moved.pdf"))
        func save(_ tool: Tool, _ name: String, _ sheets: [Sheet], _ options: ExportOptions = ExportOptions()) throws {
            let job = ExportJob(pages: sheets, tool: tool, options: options, originals: [:])
            _ = try job.execute(to: file(name)) { _, _ in }
        }
        var find = PageSearch()
        find.term = "材料"
        find.replacement = "物料"
        find.hits = try find.locate(in:pages) { _ in }
        try expect(find.hits.count == 8,"四页标题和表头")
        let revisions = try find.revised(pages,chosen:find.hits,in:file("revision")) { _,_ in }
        try save(.find,"native-batch.pdf",revisions)
        var opts = ExportOptions()
        var chapters = pages
        chapters[0].chapter = "说明 A"
        chapters[2].chapter = "第二部分 🗂"
        try save(.outline,"chapters.pdf",chapters)
        try "第 1 页 文件夹 牛皮纸袋 日期 经办人".write(to:file("汉字.txt"),atomically:true,encoding:.utf8)
        try TextInput.convert(file("汉字.txt"),to:file("characters.pdf"))
        try save(.visual,"visual.pdf",[pages[0],pages[2]])
        try FormTests.sample(file("form.pdf"))
        var form = try FormDraft.read(PDFEngine.load(file("form.pdf")))
        form.values["Name"] = "测试中文 Sample"
        form.values["Room"] = "B"
        form.values["Copy"] = "Yes"
        form.values["City"] = "Shanghai"
        try form.write(to:file("filled.pdf"))
        try FormDraft.flatten(file("filled.pdf"),to:file("flattened.pdf"))
        try save(.compare,"comparison.html",[pages[0],pages[2]])
        let found = try PageSearch(term:"PRIVATE-182").locate(in:pages) { _ in }
        try expect(found.count == 1,"搜索被遮盖的测试标记")
        var searchHit = pages[0]
        searchHit.notes = [PageNote(kind:.cover,box:found[0].box.insetBy(dx:-0.003,dy:-0.003))]
        try save(.find,"search-cover.pdf",[searchHit])
        opts.layout.pattern = .four
        opts.layout.border = true
        try save(.layout, "layout.pdf", pages, opts)
        opts.layout.pattern = .booklet
        try save(.layout, "booklet.pdf", pages, opts)
        try save(.slice, "divided.pdf", pages, opts)
        opts.mark.text = "仅供审阅"
        opts.mark.numbered = true
        try save(.mark, "marked.pdf", pages, opts)
        var delivery = ExportOptions()
        delivery.mark = opts.mark
        delivery.delivery.marked = true
        delivery.delivery.style.clearProperties = true
        delivery.delivery.secure = true
        delivery.password = "sample-open-2026"
        delivery.confirmation = delivery.password
        try save(.organize,"delivery-protected.pdf",pages,delivery)
        delivery.delivery.secure = false
        delivery.delivery.style.quality = .compact
        delivery.delivery.style.imageOnly = true
        try save(.organize,"delivery-scan.pdf",pages,delivery)
        var record = pages[0]
        record.notes = [
            PageNote(kind:.text, box: CGRect(x: 0.23,y: 0.68,width: 0.16,height: 0.035), color: .blue, value: "样本签注"),
            PageNote(kind:.highlight, box: CGRect(x: 0.08,y: 0.31,width: 0.11,height: 0.044), color:.gold),
            PageNote(kind:.tick, box: CGRect(x: 0.82,y: 0.392,width: 0.04,height: 0.035), color: .red)
        ]
        try save(.annotate, "notes.pdf", [record])
        record.notes.append(PageNote(kind:.cover, box: CGRect(x: 0.24,y: 0.14,width: 0.28,height: 0.06)))
        try save(.redact, "covered.pdf", [record])
        record.rotateClockwise()
        try save(.redact, "rotated-cover.pdf", [record])
        try save(.join, "joined.pdf", Array(pages.prefix(2)))
        var trim = pages[0]
        trim.crop = CGRect(x:0.125,y:0.25,width:0.75,height:0.625)
        try save(.crop,"clip-vector.pdf",[trim])
        var pixels = ExportOptions()
        pixels.clipToPixels = true
        try save(.crop,"clip-pixels.pdf",[trim],pixels)
        EffectsTests.fixture(file("lecture.pdf"),image:true)
        try save(.join,"stack.pdf",PDFEngine.load(file("lecture.pdf")))
        let stack = try PDFEngine.load(file("stack.pdf"))[0]
        try save(.layout,"nested.pdf",[stack,stack.duplicate()])
        var budget = ExportOptions()
        budget.compression = 3
        budget.pdfLimitKB = 125
        try save(.compress,"nested-compressed.pdf",PDFEngine.load(file("nested.pdf")),budget)
        try save(.docx, "table.docx", pages)
        var positional = ExportOptions()
        positional.wordLayout = .boxes
        try save(.docx,"positioned.docx",Array(pages.prefix(2)),positional)
        try WordConverter.convert(file("positioned.docx"),to:file("positioned.pdf"))
        try save(.xlsx, "table.xlsx", pages)
        if TableVision.available {
            var region = pages[0]
            region.crop = CGRect(x:30.0/558,y:162.0/744,width:498.0/558,height:273.0/744)
            var image = ExportOptions()
            image.format = .png
            image.pixels = 3600
            try save(.raster,"table-area.png",[region],image)
            var cells = ExportOptions()
            cells.worksheets.tablesOnly = true
            let batch = ExportJob(pages:[region,Sheet(source:file("table-area.png"))],
                                  tool:.xlsx,options:cells,originals:[:])
            let books = try await batch.preparingTables { _,_ in }
            _ = try books.execute(to:file("table-area.xlsx")) { _,_ in }
        }
        opts.numericCells = true
        try save(.xlsx, "numbers.xlsx", pages, opts)
        let holes = try TestFiles()
        defer { holes.clean() }
        try save(.xlsx, "holes.xlsx", [TableTests.sample(holes)], opts)
        var collect = ExportOptions()
        collect.numericCells = true
        collect.worksheets.combine = true
        collect.worksheets.skipRepeatedHeader = true
        try save(.xlsx,"combined.xlsx",WorksheetTests.sample(holes),collect)
        try TableVisionTests.sample(file("grid.png"))
        try save(.pptx, "slides.pptx", pages)
        opts.editableSlides = true
        var rotated = pages[1]
        rotated.rotateClockwise()
        try save(.pptx, "editable.pptx", [pages[0], rotated], opts)
        try WordConverter.convert(file("editable.pptx"), to: file("editable.pdf"))
        let photo = try ScanTests.photo(file("scan-test.png"))
        opts.scan.searchable = true
        try save(.scan, "scan.pdf", [photo], opts)
        opts.scan.searchable = false
        opts.scan.style = .mono
        try save(.scan, "mono.pdf", [photo], opts)
        let drawing = try CutoutTests.sample(file("object.png"))
        try save(.cutout, "object-alpha.png", [drawing], opts)
        opts.cards.template = .inch
        opts.cards.stock = .fourBySix
        opts.cards.replaceBackground = .blue
        try save(.cards, "prints.pdf", [drawing], opts)
        opts.photo.limitKB = 22
        try save(.resize, "compressed.jpg", [try PictureTests.sample(file("color.png"))], opts)
        try directory.path.write(to: build.appendingPathComponent("current-qa"), atomically: true, encoding: .utf8)
        print("OK  generated samples \(directory.lastPathComponent)")
    }
    static func materials(_ input:URL) {
        var box = CGRect(x: 0, y: 0, width: 480, height: 640)
        let ctx = CGContext(input as CFURL, mediaBox: &box, nil)!
        let navy = NSColor(srgbRed: 0.11, green: 0.15, blue: 0.27, alpha: 1)
        let blue = NSColor(srgbRed: 0.24, green: 0.29, blue: 0.74, alpha: 1)
        let soft = NSColor(srgbRed: 0.91, green: 0.93, blue: 0.96, alpha: 1)
        func rect(_ x: CGFloat,_ y: CGFloat,_ width: CGFloat,_ height: CGFloat,_ color: NSColor) {
            ctx.setFillColor(color.cgColor)
            ctx.fill(CGRect(x:x,y:y,width:width,height:height))
        }
        func line(_ text: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat, _ color: NSColor) {
            ctx.textPosition = CGPoint(x:x,y:y)
            CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [
                .font: NSFont(name: "PingFangSC-Regular", size: size)!,
                .foregroundColor: color
            ])), ctx)
        }
        for i in 1...4 {
            ctx.beginPDFPage(nil)
            rect(0, 567, 480, 73, navy)
            line("材料清单", 32, 595, 23, .white)
            line("第 \(i) 页", 393, 595, 15, .white)
            line("内部编号", 32, 526, 13, navy)
            line("PRIVATE-\(i)82", 122, 526, 14, blue)
            line("版本  03", 372, 526, 14, navy)
            rect(32, 456, 416, 39, soft)
            for (x, text) in [(CGFloat(42), "材料名称"),(210,"数量"),(355,"单位")] { line(text, x, 470, 14, navy) }
            for (row, value) in ["文件夹", "牛皮纸袋", "标签纸", "资料盒"].enumerated() {
                let y = 422 - CGFloat(row) * 46
                line(value, 42, y, 15, navy)
                line(String(i*100+row*3+2), 210, y, 15, navy)
                line(["个","只","张","个"][row],355,y,15,navy)
                rect(32, y-14, 416, 1, soft)
            }
            line("经办人", 32, 180, 13, navy)
            rect(95, 175, 120, 1, soft)
            line("日期", 255, 180, 13, navy)
            rect(300, 175, 148, 1, soft)
            line("FILE TOOLKIT    /    TEST", 32, 45, 10, blue)
            ctx.endPDFPage()
        }
        ctx.closePDF()
    }
}
