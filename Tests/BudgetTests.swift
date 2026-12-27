import AppKit
import PDFKit

enum BudgetTests {
    static func run() throws {
        let f = try TestFiles()
        defer { f.clean() }
        let source = f("教材.pdf")
        EffectsTests.fixture(source,image:true)
        let old = try Data(contentsOf:source)
        let pages = try PDFEngine.load(source)
        var options = ExportOptions()
        options.compression = 3
        var sizes = [Int64]()
        for kb in [5000,700,210,85] {
            options.pdfLimitKB = kb
            let target = f("target \(kb).pdf")
            let job = ExportJob(pages:pages,tool:.compress,options:options,originals:[:])
            let result = try job.execute(to:target){ _,_ in }
            let size = ExportJob.bytes(result)
            sizes.append(size)
            try expect(size > 0 && size <= kb*1000, "超过体积上限 \(kb) KB，实际 \(size) 字节")
            let doc = PDFDocument(url: result)!
            try expect(doc.pageCount == 2 && doc.string?.contains("文档测试 FileToolkit") == true, "压缩后应保留可选择的文字")
            try expect(doc.page(at:1)?.rotation==90 && doc.page(at:1)?.bounds(for:.cropBox).width == 510,"压缩后旋转或裁剪改变")
            if kb == 5000 { try expect(try Data(contentsOf:target)==old,"已经满足时不降低画质") }
            else { try LocalPDF.run(["--check",target.path],strict:true) }
        }
        try expect(sizes == sizes.sorted(by:>),"应在目标允许范围内优先清晰度")
        print("OK  \(old.count) bytes → \(sizes), text, page rotation and crop intact")
        for kb in [0,1,-9,Int.max] {
            options.pdfLimitKB = kb
            let job = ExportJob(pages:pages,tool:.compress,options:options,originals:[:])
            let dest = f("not-made.pdf")
            try reject("无法达到时必须明确报错") { _ = try job.execute(to:dest){ _,_ in } }
            try expect(!FileManager.default.fileExists(atPath:dest.path),"不能静默发布超限文件")
        }
        let clean = f("lossless.pdf")
        try PDFEffects.compress(source,to:clean,level:-1)
        let before = try PDFEngine.raster(pages[0],size:CGSize(width:600,height:800),fill:false,alpha:false)
        let after = try PDFEngine.raster(PDFEngine.load(clean)[0],size:CGSize(width:600,height:800),fill:false,alpha:false)
        try expect((before.dataProvider?.data as Data?) == (after.dataProvider?.data as Data?), "无损模式像素不同")
        try expect(try Data(contentsOf:source) == old,"源文件保持不变")
        print("OK  lossless pixel equality, invalid limits, no oversized outputs")
    }
}
