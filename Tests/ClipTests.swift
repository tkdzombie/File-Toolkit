import AppKit
import PDFKit

enum ClipTests {
    @MainActor static func run() async throws {
        let f = try TestFiles()
        defer { f.clean() }
        let raw = try f.pdf("装订册.pdf",pages:5,size:CGSize(width:720,height:360)) { ctx,i in
            ctx.setFillColor(NSColor.red.cgColor)
            ctx.fill(CGRect(x:0,y:0,width:360,height:360))
            ctx.setFillColor(NSColor.blue.cgColor)
            ctx.fill(CGRect(x:360,y:0,width:360,height:360))
            for (s,x) in [("Confidential \(i)",20),("Public \(i)",400)] {
                ctx.textPosition = CGPoint(x:x,y:260)
                CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string:s,attributes:[.font:NSFont.systemFont(ofSize:20)])),ctx)
            }
        }
        let desk = Desk()
        defer {desk.cleanup()}
        desk.load([raw],as:.crop)
        try await BatchTests.wait(desk)
        let box = CGRect(x:0.5,y:0,width:0.5,height:1)
        desk.setCrop(box,for:desk.pages[0].id)
        desk.options.range = "1"
        let ordinary = try desk.job().execute(to:f("普通裁边.pdf")) { _,_ in }
        try expect(PDFDocument(url:ordinary)?.page(at:0)?.bounds(for:.cropBox).width == 360,"保留文字的裁剪框")
        desk.options.clipToPixels = true
        let out = try desk.job().execute(to:f("仅可见.pdf")) { _,_ in }
        let doc = PDFDocument(url:out)
        try expect(doc?.pageCount == 1 && doc?.page(at:0)?.bounds(for:.mediaBox).size == CGSize(width:360,height:360) &&
                   doc?.page(at:0)?.numberOfCharacters == 0,"框外图像与隐藏原文不应写入")
        let assets = ExportJob(pages:try PDFEngine.load(out),tool:.extract,options:.init(),originals:[:])
        let folder = try assets.execute(to:f.root) { _,_ in }
        let contents = try FileManager.default.contentsOfDirectory(at:folder,includingPropertiesForKeys:nil)
        try expect(contents.count == 1,"裁剪结果只有一张可见位图")
        let image = NSBitmapImageRep(data:try Data(contentsOf:contents[0]))!
        try expect(image.pixelsWide == image.pixelsHigh && image.pixelsWide > 1500, "原始宽度不应藏在嵌入图中")
        for x in [6,image.pixelsWide/2,image.pixelsWide-7] {
            let color = image.colorAt(x:x,y:64)!.usingColorSpace(.deviceRGB)!
            try expect(color.blueComponent > 0.95 && color.redComponent < 0.06,"任何位置都不应残留框外红色图像")
        }
        for mode in [Tool.join,.layout,.compress,.split,.organize,.mark,.clean,.annotate,.word,.photo,.edit] {
            desk.changeTool(mode)
            if mode == .mark { desk.options.mark.text = "Sample" }
            let copy = try desk.job().execute(to:f("保留选框-\(mode.rawValue).pdf")) { _,_ in }
            guard let doc = PDFDocument(url:copy), let first = doc.page(at:0) else { throw DeskError("无法打开 \(mode.title) 导出") }
            try expect(!(doc.string ?? "").contains("Confidential") && !(doc.string ?? "").contains("Public"),
                       "\(mode.title) 不能恢复已选择移除的内容流")
            try expect(first.annotations.isEmpty,"不得带回注释")
            let images = ExportJob(pages:try PDFEngine.load(copy),tool:.extract,options:.init(),originals:[:])
            let dir = try images.execute(to:f.root){ _,_ in }
            let entries = try FileManager.default.contentsOfDirectory(at:dir,includingPropertiesForKeys:nil)
            try expect(entries.count == 1,"\(mode.title) 应只存在可见的半张图")
            let im = NSBitmapImageRep(data:try Data(contentsOf:entries[0]))!
            let c = im.colorAt(x:im.pixelsWide/8,y:im.pixelsHigh/2)!.usingColorSpace(.deviceRGB)!
            try expect(im.pixelsWide == im.pixelsHigh && c.blueComponent > 0.9 && c.redComponent < 0.1,
                       "\(mode.title) 中的图片仍包含已裁掉的像素")
        }
        print("OK  visible-only setting survives eleven downstream PDF operations")
        desk.changeTool(.slice)
        desk.setCrop(Sheet.full,for:desk.pages[0].id)
        desk.options.clipToPixels = true
        desk.options.slice.reverse = true
        let pair = try desk.job().execute(to:f("图片分割.pdf")) { _,_ in }
        let sides = try PDFEngine.load(pair)
        try expect(sides.count == 2 && (PDFDocument(url:pair)?.string ?? "").trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,"分别固化两半")
        for (i,side) in sides.enumerated() {
            let bitmap = try PDFEngine.preview(side,maxPixels:200)
            let pixel = NSBitmapImageRep(data:bitmap.tiffRepresentation!)!.colorAt(x:32,y:165)!.usingColorSpace(.deviceRGB)!
            try expect(i == 0 ? pixel.blueComponent > 0.95 : pixel.redComponent > 0.95,"反向对开顺序")
        }
        var settings = ExportOptions()
        DragPreset.capture(.slice,desk.options)?.apply(to:&settings)
        try expect(settings.clipToPixels && settings.slice.reverse,"分割预设不丢弃框外数据处理方式")
        print("OK  visible-only crop/slice, independent raster inspection, reversed halves and preset")
        let dim = try CropDimensions(desk.pages[0])
        try expect(abs(dim.width-254) < 0.001 && abs(dim.height-127) < 0.001,"毫米尺寸")
        let precise = try dim.rect(top:"12.7",bottom:"25.4",left:"25.4",right:"50.8")
        try expect(abs(precise.minX-0.1) < 0.0001 && abs(precise.minY-0.1) < 0.0001 && abs(precise.width-0.7) < 0.0001 && abs(precise.height-0.7) < 0.0001,"四边尺寸")
        for bad in ["-0.1","nan","1e99","abc","126.2",""] {
            try reject("拒绝无效尺寸 \(bad)") { _ = try dim.rect(top:bad,bottom:"1",left:"1",right:"1") }
        }
        desk.changeTool(.crop)
        desk.clearRange()
        desk.setCrop(precise,for:desk.pages[0].id)
        desk.cropAll(.alternating)
        try expect(abs(desk.pages[1].crop.minX-0.2) < 0.0001 && desk.pages[4].crop == precise,"奇偶镜像裁边")
        desk.undo()
        desk.options.range = "1,3,5"
        desk.cropAll(.selection)
        try expect(desk.pages.map(\.hasCrop) == [true,false,true,false,true],"仅裁选中页")
        let png = try PictureTests.sample(f("像素.png"))
        let pixels = try CropDimensions(png)
        try expect(pixels.width == 900 && pixels.height == 540,"图片按像素裁剪")
        print("OK  metric and pixel margins, validation, mirrored gutters, selection and undo")
    }
}
