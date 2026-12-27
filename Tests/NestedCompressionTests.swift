import AppKit
import PDFKit

enum NestedCompressionTests {
    static func run() throws {
        let f = try TestFiles()
        defer { f.clean() }
        let source = f("配图讲义.pdf")
        EffectsTests.fixture(source, image:true)
        let input = try PDFEngine.load(source)
        let joined = f("上下拼页.pdf")
        try PDFEngine.export(input,to:joined,paper:.original,margin:0,join:.vertical,gap:8)
        let pages = try PDFEngine.load(joined)
        var options = ExportOptions()
        options.layout.pattern = .four
        let grid = try ExportJob(pages:pages + [pages[0].duplicate()],tool:.layout,options:options,originals:[:])
            .execute(to:f("拼版.pdf")) { _,_ in }
        for (i,url) in [joined,grid].enumerated() {
            let before = try Data(contentsOf:url)
            let target = f("压缩\(i).pdf")
            try PDFEffects.compress(url,to:target,level:2)
            let size = ExportJob.bytes(target)
            try expect(size > 0 && size < before.count / 2,"拼接或拼版中的照片应当压缩 \(i) \(before.count) → \(size)")
            let limited = f("限值\(i).pdf")
            try PDFEffects.compress(url,to:limited,level:3,limitKB:125)
            try expect(ExportJob.bytes(limited) <= 125_000,"多层照片仍可控制大小")
            guard let initial = PDFDocument(url:url)?.page(at:0), let text = initial.string, text.contains("FileToolkit")
            else { throw DeskError("示例缺少文字") }
            for copy in [target,limited] {
                try LocalPDF.run(["--check",copy.path],strict:true)
                let new = PDFDocument(url:copy)
                let page = new?.page(at:0)
                try expect(new?.pageCount == 1 && page?.string == text && page?.bounds(for:.cropBox) == initial.bounds(for:.cropBox),
                           "压缩不应改变版式、文字或页数")
                let scratch = try Scratch()
                defer { scratch.clean() }
                let images = try PDFImages.index(copy,in:scratch).pages.flatMap(\.images)
                try expect(!images.isEmpty && images.allSatisfy { ($0.height ?? 0) >= 300 && ($0.height ?? Int.max) < 2600 },
                           "保证保留图片并确实缩小了尺寸")
            }
            try expect(try Data(contentsOf:url) == before,"压缩拼版必须保留原件")
            print("OK  composed depth \(i+1)  \(before.count) → \(size) bytes, limited \(ExportJob.bytes(limited)), text intact")
        }
    }
}
