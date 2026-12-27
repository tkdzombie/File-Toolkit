import AppKit
import PDFKit
import ImageIO

enum DamageTests {
    @MainActor static func run() async throws {
        let f = try TestFiles()
        defer { f.clean() }
        let fm = FileManager.default
        let image = try PictureTests.sample(f("正常.png"))
        let png = try Data(contentsOf:image.source)
        let cg = CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithData(png as CFData,nil)!,0,nil)!
        let jpeg = try PhotoEngine.data(cg,codec:.jpg,dpi:240,quality:0.92)
        var failures = [String]()
        var brokenCRC = png
        guard let payload = png.range(of:Data("IDAT".utf8)) else { throw DeskError("找不到测试图片数据") }
        brokenCRC[payload.upperBound + 6] ^= 0x10
        let damaged = [("截断.png",Data(png.prefix(png.count/2))), ("错误校验.png",brokenCRC),
                       ("截断.jpg",Data(jpeg.prefix(jpeg.count*2/3))),
                       ("空白.jpg",Data()),
                       ("假图片.png",Data("ordinary text".utf8))]
        for (name,data) in damaged {
            let bad = f(name)
            try data.write(to:bad)
            let output = f(name+".pdf")
            do {
                let value = try Imported.read([image.source,bad],in:f.root) { _ in }
                let job = ExportJob(pages:value.pages,tool:.photo,options:.init(),originals:value.originals)
                _ = try job.execute(to:output) { _,_ in }
                failures.append(name)
            } catch {
                try expect(!fm.fileExists(atPath:output.path),"坏文件不得留下半成品")
            }
        }
        try expect(failures.isEmpty,"损坏图片不应生成缺失内容的 PDF \(failures)")
        let intact = f("尾部还有数据.jpg")
        try (jpeg + Data("Trailing content".utf8)).write(to:intact)
        try expect(try PDFEngine.load(intact).count == 1,"合法的附加尾部数据")
        let comment = Data([0xff,0xfe,0,8,0xff,0xd9,0x30,0x31,0x32,0x33])
        let embedded = f("内部缩略图结尾.jpg")
        try (jpeg.prefix(2) + comment + jpeg.dropFirst(2).dropLast(2)).write(to:embedded)
        try reject("图片内部注释中包含 EOI 不能误认整个图片完整") { _ = try PDFEngine.load(embedded) }
        print("OK  truncated PNG and JPEG, empty and mislabelled image, all-or-nothing batch")
        let pdf = try f.pdf("导出样本.pdf")
        let earlier = try Data(contentsOf:pdf)
        let alias = f("来源链接.pdf")
        try fm.createSymbolicLink(at:alias,withDestinationURL:pdf)
        try reject("避免链接导入后直到导出才失败") { _ = try Imported.read([alias],in:f.root) { _ in } }
        let corrupted = f("错误.pdf")
        try Data(earlier.prefix(48)).write(to:corrupted)
        try reject("不接受仅有开头的 PDF") { _ = try Imported.read([corrupted],in:f.root) { _ in } }
        let desk = Desk()
        defer {desk.cleanup()}
        desk.load([pdf])
        try await BatchTests.wait(desk)
        let old = desk.pages.map(\.id)
        desk.load([f("截断.jpg")])
        try await BatchTests.wait(desk)
        try expect(desk.error != nil && desk.pages.map(\.id) == old && desk.history.isEmpty,"追加损坏的图片不改变工作区")
        desk.error = nil
        let input = desk.pages
        try fm.removeItem(at:pdf)
        try reject("导出前文件移走") { _ = try desk.job().execute(to:f("不应出现.pdf")) {_,_ in } }
        try earlier.write(to:pdf)
        try reject("同名原件已经更换") { _ = try InputSnapshot(input) }
        try expect(!fm.fileExists(atPath:f("不应出现.pdf").path),"没有发布错误结果")
        print("OK  broken PDF, source link, transactional import, missing source, same-name replacement")
    }
}
