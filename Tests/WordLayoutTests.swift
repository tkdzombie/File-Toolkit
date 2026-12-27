import AppKit
import PDFKit

enum WordLayoutTests {
    static func run() throws {
        let f = try TestFiles()
        defer { f.clean() }
        let first = try TableTests.sample(f)
        var second = first.duplicate()
        second.crop = CGRect(x:0,y:0,width:1,height:0.5)
        second.rotateClockwise()
        var o = ExportOptions()
        func write(_ pages:[Sheet],_ mode: WordLayout,_ name:String) throws -> URL {
            o.wordLayout = mode
            return try ExportJob(pages:pages,tool:.docx,options:o,originals:[:]).execute(to:f(name)){ _,_ in }
        }
        let layout = try write([first,second],.boxes,"排版.docx")
        let xml = try officePart(layout,"word/document.xml")
        try expect(xml.contains("<w:txbxContent>") && xml.contains("标签纸") && xml.contains("A &amp; B"),"应生成可编辑文本框")
        try expect(xml.components(separatedBy:"End of table").count == 2 && xml.components(separatedBy:"标签纸").count == 2,
                   "手动旋转后不能再覆盖会被重排的文字")
        try expect(xml.contains(#"<w:pgSz w:w="7200" w:h="10000""#) && xml.contains(#"<w:pgSz w:w="5000" w:h="7200""#),
                   "DOCX 各节的纸面必须精确到 twip")
        let fixed = try write([first,second],.image,"原页.docx")
        let all = try officePart(fixed,"word/document.xml")
        try expect(!all.contains("标签纸") && all.components(separatedBy:"<pic:pic>").count == 3,"图片模式只嵌可见页面")
        try WordConverter.convert([.init(source:layout,target:f("out.pdf")),.init(source:fixed,target:f("fixed.pdf"))])
        if ProcessInfo.processInfo.environment["TOOLKIT_LAYOUT_PROBE"] == "1" {
            let dir = URL(fileURLWithPath:FileManager.default.currentDirectoryPath).appendingPathComponent(".build/doc-layout-" + UUID().uuidString)
            try FileManager.default.copyItem(at:f.root,to:dir)
            try dir.path.write(to:dir.deletingLastPathComponent().appendingPathComponent("doc-layout"),atomically:true,encoding:.utf8)
        }
        for name in ["out.pdf","fixed.pdf"] {
            guard let doc = PDFDocument(url:f(name)) else { throw DeskError("无法读回 Word 排版") }
            try expect(doc.pageCount == 2,"跨页节产生多余页面 \(doc.pageCount)")
            for (i,expected) in [CGSize(width:360,height:500), CGSize(width:250,height:360)].enumerated() {
                let page = doc.page(at:i)!
                let size = page.bounds(for:.mediaBox).applying(page.transform(for:.mediaBox)).size
                // LibreOffice rounds this custom 500pt edge to 176mm on PDF export.
                try expect(abs(size.width-expected.width)<1.5 && abs(size.height-expected.height)<1.5, "Word 页尺寸 \(size) 预期 \(expected)")
                if name=="out.pdf" && i == 0 {
                    let text = page.string?.filter { !$0.isWhitespace } ?? ""
                    try expect(text.contains("标签纸") && text.contains("A&B") && text.contains("Endoftable"),"Word 第 \(i+1) 页文字 \(text)")
                }
            }
        }
        let rotated = try PDFEngine.load(f("out.pdf"))[1]
        let expected = try PDFEngine.load(f("fixed.pdf"))[1]
        let canvas = CGSize(width:500,height:720)
        let actual = try PDFEngine.raster(rotated,size:canvas,fill:false,alpha:false)
        let reference = try PDFEngine.raster(expected,size:canvas,fill:false,alpha:false)
        try expect((actual.dataProvider?.data as Data?) == (reference.dataProvider?.data as Data?),"旋转页面必须与图片版逐像素一致")
        let fixedSheet = try PDFEngine.load(f("fixed.pdf"))[0]
        let pixels = try PDFEngine.raster(fixedSheet,size:CGSize(width:360,height:500),fill:false,alpha:false)
        try expect((pixels.dataProvider?.data as Data?)?.filter({ $0 < 80 }).count ?? 0 > 200, "图片版背景为空")
        let plain = try write([first],.flow,"正文.docx")
        try expect(try officePart(plain,"word/document.xml").contains("<w:tbl>"),"正文模式保留表格")
        print("OK  editable Word positions and original-page PNG, mixed sizes, crop & rotation, real Office reopened")
    }
}
