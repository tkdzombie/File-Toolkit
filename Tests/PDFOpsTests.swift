import AppKit
import PDFKit

enum PDFOpsTests {
    static func run() throws {
        let f = try TestFiles()
        defer { f.clean() }
        let base = try f.pdf("业务 #100%.pdf", pages: 2)
        let plain = f("报告.pdf")
        let source = PDFDocument(url: base)!
        source.documentAttributes = [PDFDocumentAttribute.authorAttribute: "敏感作者", PDFDocumentAttribute.titleAttribute: "测试标题"]
        try expect(source.write(to: plain), "写入样本")
        let original = try Data(contentsOf: plain)
        let pages = try PDFEngine.load(plain)
        func export(_ mode: Tool, _ name: String, _ options: ExportOptions = .init()) throws -> URL {
            let job = ExportJob(pages: pages, tool: mode, options: options, originals: [:])
            return try job.execute(to: f(name)) { _,_ in }
        }
        try expect(!Tool.shouldRun(.protect, files: [plain]), "设置密码必须在导出前预览")
        try reject("缺少密码时必须停止") { _ = try export(.protect, "空密码.pdf") }
        var options = ExportOptions()
        options.password = "合同样本-@ abc 001"
        options.confirmation = "输入不同"
        try reject("不一致的密码必须停止") { _ = try export(.protect, "不一致.pdf", options) }
        for invalid in ["  ", "a\n--test", "🚢", String(repeating: "长", count: 45)] {
            options.password = invalid
            options.confirmation = invalid
            try reject("空白、超长与控制符必须拒绝") { _ = try export(.protect, "无效.pdf", options) }
        }
        for password in ["合同样本-@ abc 001", "--@File Toolkit % test"] {
            options.password = password
            options.confirmation = password
            let secured = try export(.protect, UUID().uuidString + ".pdf", options)
            let doc = PDFDocument(url: secured)!
            try expect(doc.isLocked && doc.isEncrypted, "PDF 必须要求输入打开密码")
            try expect(doc.unlock(withPassword: password) && doc.pageCount == 2, "设置的密码能打开这份 PDF")
            try expect(doc.string?.contains("第 2 页") == true, "加密保留内容")
        }
        try expect(try Data(contentsOf: plain) == original, "未改动原 PDF")
        print("OK  new password, UTF-8, validation, round-trip")
        let clean = try export(.clean, "已清理.pdf")
        let cleaned = PDFDocument(url: clean)!
        let attrs = cleaned.documentAttributes
        try expect(attrs?[PDFDocumentAttribute.authorAttribute] == nil && attrs?[PDFDocumentAttribute.titleAttribute] == nil &&
                   attrs?[PDFDocumentAttribute.modificationDateAttribute] == nil, "删除 PDF 作者、标题和修改日期字段")
        try expect(cleaned.pageCount == 2 && cleaned.string?.contains("第 2 页") == true, "清理保留内容")
        print("OK  document-level metadata removal")
        let photo = try f.pdf("插图.pdf", pages: 2) { ctx, i in
            let rgb = CGContext(data: nil, width: 480, height: 280, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
            rgb.setFillColor(NSColor.blue.cgColor)
            rgb.fill(CGRect(x: 0, y: 0, width: 480, height: 140))
            rgb.setFillColor((i == 0 ? NSColor.red : NSColor.green).cgColor)
            rgb.fill(CGRect(x: 0, y: 140, width: 480, height: 140))
            ctx.draw(rgb.makeImage()!, in: CGRect(x: 0, y: 0, width: 360, height: 210))
        }
        let art = try PDFEngine.load(photo)
        let assets = ExportJob(pages: [art[1]], tool: .extract, options: .init(), originals: [:])
        let output = try assets.execute(to: f.root) { _,_ in }
        let results = try FileManager.default.contentsOfDirectory(at: output, includingPropertiesForKeys: nil)
        try expect(output.hasDirectoryPath && results.count == 1 && results[0].pathExtension == "png", "提取仅指定页图片到独立文件夹")
        let bitmap = NSBitmapImageRep(data: try Data(contentsOf: results[0]))!
        try expect(bitmap.pixelsWide == 480 && bitmap.pixelsHigh == 280, "保持内嵌像素")
        let top = bitmap.colorAt(x: 200, y: 30)!.usingColorSpace(.deviceRGB)!
        let bottom = bitmap.colorAt(x: 200, y: 250)!.usingColorSpace(.deviceRGB)!
        try expect(top.greenComponent > 0.8 && bottom.blueComponent > 0.8, "颜色和上下朝向")
        let blank = ExportJob(pages: pages, tool: .extract, options: .init(), originals: [:])
        try reject("纯文字页提取不到图片应提示") { _ = try blank.execute(to: f.root) { _, _ in } }
        print("OK  selected embedded image, dimensions, colors and orientation")
    }
}
