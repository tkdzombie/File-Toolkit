import Foundation
import PDFKit

enum WordTests {
    @MainActor static func compatibilityPreview() async throws {
        let f = try TestFiles()
        let desk = Desk()
        defer { desk.cleanup(); f.clean() }
        let file = f("需要核对.docx")
        try TextEngine.writeWord([[["中文排版"]]],to:file)
        desk.load([file],as:.word,direct:true)
        try await BatchTests.wait(desk)
        try expect(desk.error == nil && desk.current?.wordEngine == .libreOffice &&
                   desk.result == nil && !desk.quickResult && !FileManager.default.fileExists(atPath:f("需要核对.pdf").path),
                   desk.error ?? "兼容排版应先预览，避免直接保存分页不一致的 PDF")
        desk.quickSave()
        try await BatchTests.wait(desk)
        try expect(desk.result.flatMap { PDFDocument(url:$0) }?.pageCount == 1,desk.error ?? "确认预览后可以保存")
        print("OK  compatibility mode previews before saving")
    }

    // Opt in on a Mac with Word and SimSun. The regular suite remains offline.
    @MainActor static func pagination() async throws {
        let f = try TestFiles()
        defer { f.clean() }
        let source = f("一页 #100%.DOCX")
        let rows = (1...44).map { n in
            """
            <w:p><w:pPr><w:spacing w:before="0" w:after="0" w:line="240" w:lineRule="auto"/></w:pPr>
            <w:r><w:rPr><w:rFonts w:ascii="宋体" w:hAnsi="宋体" w:eastAsia="宋体"/><w:sz w:val="24"/></w:rPr>
            <w:t>\(n) 中文文档排版测试，核对页底文字。</w:t></w:r></w:p>
            """
        }.joined()
        try OfficeWriter.package(source, main:"word/document.xml") { p in
            try p.xml("word/document.xml","""
            <w:document xmlns:w="\(AssemblyTests.w)"><w:body>\(rows)
            <w:sectPr><w:pgSz w:w="11906" w:h="16838"/>
            <w:pgMar w:top="1440" w:right="1440" w:bottom="1440" w:left="1440" w:header="720" w:footer="720" w:gutter="0"/>
            </w:sectPr></w:body></w:document>
            """,type:"wordprocessingml.document.main")
        }
        let before = try Data(contentsOf:source)
        let desk = Desk(wordEngine:.microsoft)
        defer { desk.cleanup() }
        desk.load([source],direct:true)
        try await BatchTests.wait(desk)
        guard let file = desk.result, let page = desk.current, desk.quickResult else {
            throw DeskError(desk.error ?? "拖入 DOCX 后未生成 PDF")
        }
        try expect(desk.pages.count == 1 && page.wordEngine == .microsoft,"Word 一页的宋体正文被排成 \(desk.pages.count) 页")
        try expect(try Data(contentsOf:file) == Data(contentsOf:page.source),"默认保存不得重绘 Word 导出的 PDF")
        let pdf = PDFDocument(url:file)
        let text = pdf?.page(at:0)?.string?.filter { !$0.isWhitespace } ?? ""
        try expect(pdf?.pageCount == 1 && text.contains("44中文文档排版测试"),"成品须保留末行")
        try expect(try Data(contentsOf:source) == before,"原件被修改")
        print("OK  Word pagination · 44 lines on one A4 page · original unchanged")

        desk.reset()
        let illustrated = f("图文.docx"), legacy = f("页末插图.DOC")
        let paragraph = """
        <w:p><w:pPr><w:spacing w:line="400" w:lineRule="exact"/></w:pPr><w:r><w:t>Body</w:t></w:r></w:p>
        """
        try AssemblyTests.fixture(illustrated,title:"Layout",color:"2255AA",landscape:false,
            photo:AssemblyTests.data(.init(red:1,green:0,blue:0,alpha:1)),header:false,
            beforePicture:String(repeating:paragraph,count:24),
            extra:"<w:p><w:r><w:t>Figure 2</w:t></w:r></w:p>")
        try WordConverter.convert([.init(source:illustrated,target:legacy)],format:.doc)
        let binary = try Data(contentsOf:legacy)
        desk.load([legacy],as:.word,direct:true)
        try await BatchTests.wait(desk)
        guard let saved = desk.result, let layout = PDFDocument(url:saved),
              desk.current?.wordEngine == .microsoft else {
            throw DeskError(desk.error ?? "旧版 DOC 未使用 Microsoft Word 直接导出")
        }
        try expect(layout.pageCount == 1 && layout.page(at:0)?.string?.contains("Figure 2") == true,
                   "DOC 页末图注被挤到下一页")
        try expect(try Data(contentsOf:legacy) == binary,"DOC 原件被修改")
        print("OK  legacy DOC · one page with picture and caption · original unchanged")

        desk.reset()
        let second = f("两页.docx"), book = f("表格.xlsx")
        try WordBoundaryTests.write(second,"""
        <w:p><w:r><w:t>First</w:t><w:br w:type="page"/><w:t>Second</w:t></w:r></w:p>
        """)
        try OfficeWriter.workbook([[["Middle"]]],to:book)
        try expect(desk.receiveWheel([source,book,second],tool:.word),"快捷盘未接收 Word 和表格")
        guard let card = desk.wheelPreview else { throw DeskError("未生成快捷盘预览") }
        defer { desk.discardWheel(card) }
        try await BatchTests.wait(card.work)
        let pages = card.work.pages
        try expect(pages.map(card.work.original) == [source,book,second,second] &&
                   pages.map(\.wordEngine) == [.microsoft,nil,.microsoft,.microsoft],
                   card.work.error ?? "混排顺序、手动分页或排版程序不符")
        for (page, marker) in zip(pages, ["44","Middle","First","Second"]) {
            let text = PDFDocument(url:page.source)?.page(at:page.index)?.string ?? ""
            try expect(text.contains(marker),"找不到 \(marker)")
        }
        print("OK  native Word, spreadsheet, explicit two-page Word break in wheel order")

        let linked = f("外链.docx")
        try OfficeWriter.package(linked,main:"word/document.xml") { p in
            try p.xml("word/document.xml","""
            <w:document xmlns:w="\(AssemblyTests.w)"><w:body><w:p><w:r><w:t>Sample</w:t></w:r></w:p></w:body></w:document>
            """,type:"wordprocessingml.document.main")
            try p.xml("word/_rels/document.xml.rels","""
            <Relationships xmlns="\(OfficeLink.ns)">
            <Relationship Id="rId1" Type="\(OfficeWriter.rel)/image" TargetMode="External" Target="\(f("missing.jpg").absoluteString)"/>
            </Relationships>
            """)
        }
        let failed = f("拒绝外部资源")
        try reject("不得自动加载外部图片或悄悄换用其他程序") {
            _ = try Imported.read([source,linked],in:failed,wordEngine:.microsoft) { _ in }
        }
        try expect(try FileManager.default.contentsOfDirectory(atPath:failed.path).isEmpty,"失败后不能留下半批文件")
        print("OK  linked resources rejected, no partial batch or silent retry")
    }

    @MainActor static func main() async throws {
        if ProcessInfo.processInfo.environment["TOOLKIT_TEST_WORD"] == "1" { try await pagination() }
        try await compatibilityPreview()
        let fm = FileManager.default
        if fm.isExecutableFile(atPath: ".build/office/LibreOffice.app/Contents/MacOS/soffice") {
            try expect(WordConverter.engineName == "内置 LibreOffice", "兼容模式应优先使用内置组件")
        }
        print("Engine  \(WordConverter.engineName)")
        let folder = fm.temporaryDirectory.appendingPathComponent("Word Tests \(UUID().uuidString)")
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: folder) }
        let text = folder.appendingPathComponent("例子.txt")
        try "中文文档测试\n".write(to: text, atomically: true, encoding: .utf8)

        for ext in ["docx", "doc"] {
            let source = folder.appendingPathComponent("中文 100% #1.\(ext)")
            let result = folder.appendingPathComponent("结果 \(ext).pdf")
            let generator = Process()
            generator.executableURL = URL(fileURLWithPath: "/usr/bin/textutil")
            generator.arguments = ["-convert", ext, "-font", "PingFang SC", "-fontsize", "24",
                                   "-output", source.path, text.path]
            try generator.run()
            generator.waitUntilExit()
            precondition(generator.terminationStatus == 0)
            let original = try Data(contentsOf: source)
            if ext == "doc" {
                try expect(WordPDFEngine.microsoft.renderer(for:"DOC") == .microsoft &&
                           WordPDFEngine.libreOffice.renderer(for:"doc") == .libreOffice,
                           "DOC 应沿用用户选择的排版程序")
                try MicrosoftWordPDF.validate(source)
                let copy = folder.appendingPathComponent("检查.DOC")
                // Inert directory marker only. These copies must never be opened in Word.
                var marked = original
                guard let entry = marked.range(of:Data("1Table".utf16.flatMap { [UInt8($0),0] })) else {
                    throw DeskError("样本缺少 1Table 目录项")
                }
                marked.replaceSubrange(entry,with:Data("Macros".utf16.flatMap { [UInt8($0),0] }))
                marked[entry.lowerBound+66] = 1
                try marked.write(to:copy)
                try reject("不应自动打开含宏存储的 DOC") { try MicrosoftWordPDF.validate(copy) }
                try original.prefix(512).write(to:copy)
                try reject("不应接受目录缺失的 DOC") { try MicrosoftWordPDF.validate(copy) }
                print("OK  legacy Word preflight · known document, unknown storage, truncated directory")
            }

            try WordConverter.convert(source, to: result)
            let doc = PDFDocument(url: result)
            let contents = doc?.string?.filter { !$0.isWhitespace } ?? ""
            precondition(doc?.pageCount == 1)
            precondition(contents.contains("中文文档测试"), contents)
            // Text extraction alone can succeed even when an embedded font is blank.
            let page = CGPDFDocument(result as CFURL)!.page(at: 1)!
            let blank = [UInt8](repeating: 255, count: 1000 * 1000)
            var rendered = blank
            rendered.withUnsafeMutableBytes { buffer in
                let ctx = CGContext(data: buffer.baseAddress, width: 1000, height: 1000,
                                    bitsPerComponent: 8, bytesPerRow: 1000,
                                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)!
                ctx.drawPDFPage(page)
            }
            precondition(rendered.filter { $0 < 170 }.count > 100, "Missing Chinese glyphs")
            let bytes = try Data(contentsOf: result)
            do {
                try WordConverter.convert(source, to: result)
                fatalError("Expected rejection for existing file")
            } catch {}
            let unchanged = try Data(contentsOf: result) == bytes && Data(contentsOf: source) == original
            precondition(unchanged)
            print("OK  \(ext) -> PDF, \(bytes.count) bytes, \(contents)")
        }

        let bad = folder.appendingPathComponent("错误.docx")
        let result = folder.appendingPathComponent("错误.pdf")
        try Data("invalid".utf8).write(to: bad)
        do {
            try WordConverter.convert(bad, to: result)
            fatalError("Expected rejection for corrupt document")
        } catch {
            precondition(!fm.fileExists(atPath: result.path))
            print("OK  Corrupt document rejected")
        }
    }
}
