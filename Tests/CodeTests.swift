import AppKit
import PDFKit

enum CodeTests {
    static func run() throws {
        let f = try TestFiles()
        defer { f.clean() }
        try reject("空值不生成") { _ = try CodeEngine.generate("  ",as:.qr) }
        try reject("Code128 只允许打印字符") { _ = try CodeEngine.generate("归档",as:.linear) }
        try reject("二维码长度限制") { _ = try CodeEngine.generate(String(repeating:"文",count:2400),as:.qr) }
        for (i,value) in ["工具箱 1024","https://example.invalid/sample?id=6","=2+2","ABC-128"].enumerated() {
            let kind:CodeKind = i < 3 ? .qr : .linear
            let image = try CodeEngine.generate(value,as:kind)
            let first = f("scan-\(i).png")
            try image.png.write(to:first)
            let page = Sheet(source:first)
            let found = try CodeEngine.read(page)
            try expect(found.count == 1 && found[0].value == value, "二维码或条形码回读 \(kind) \(found.map(\.value))")
            try expect(found[0].box.contains(CGPoint(x:0.5,y:0.5)), "条码区域")
        }
        var sheet = Sheet(source:try f.pdf("材料.pdf"))
        let sample = try Data(contentsOf:f("scan-2.png"))
        sheet.notes.append(PageNote(kind:.stamp,box:CGRect(x:0.62,y:0.3,width:0.28,height:0.2016),image:sample))
        let job = ExportJob(pages:[sheet],tool:.annotate,options:.init(),originals:[:])
        let saved = try job.execute(to:f("Code.pdf")) { _,_ in }
        var copy = Sheet(source:saved)
        copy.rotateClockwise()
        let found = try CodeEngine.read(copy)
        try expect(found.count == 1 && found[0].value == "=2+2" && found[0].box.midY > 0.65,"嵌入 PDF + 旋转识别")
        var scan = ExportJob(pages:[copy,Sheet(source:f("scan-0.png"))],tool:.codes,options:.init(),originals:[:])
        let report = try scan.execute(to:f("out.csv")) { _,_ in }
        let text = try String(contentsOf:report,encoding:.utf8)
        try expect(text.contains("Code.pdf") && text.contains("工具箱 1024") && text.contains("\"\t=2+2\""),"批量导出页号、来源、CSV 公式保护")
        copy.crop = CGRect(x:0,y:0,width:1,height:0.5)
        try expect(try CodeEngine.read(copy).isEmpty,"已裁剪区域不读码")
        scan = ExportJob(pages:[copy],tool:.codes,options:.init(),originals:[:])
        try reject("不能生成空报告") { _ = try scan.execute(to:f("unreadable.csv")) { _,_ in } }
        try expect(!FileManager.default.fileExists(atPath:f("unreadable.csv").path),"没有空文件")
        print("OK  local QR and Code128, Unicode, URL, insertion, rotation, cropping, batch CSV and empty result")
    }
}
