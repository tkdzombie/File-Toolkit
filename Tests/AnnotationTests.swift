import AppKit
import PDFKit

enum AnnotationTests {
    @MainActor static func run() async throws {
        let f = try TestFiles()
        defer { f.clean() }
        let url = try f.pdf("Text.pdf", pages: 2, size: CGSize(width: 400, height: 500)) { ctx, i in
            for (text, y) in [("Private Example \(i+1)", 410),("Visible Content", 180)] {
                ctx.textPosition = CGPoint(x: 40, y: y)
                CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 22)])), ctx)
            }
        }
        let source = try Data(contentsOf: url)
        let desk = Desk()
        defer { desk.cleanup() }
        desk.load([url], as: .annotate)
        try await BatchTests.wait(desk)
        let page = desk.pages[0]
        let form = PageNote(kind: .text, box: CGRect(x: 0.1, y: 0.4, width: 0.65, height: 0.08), color: .blue, value: "填入文字 Sample")
        desk.applyNote(form, on: page.id)
        let ink = PageNote(kind: .ink, box: CGRect(x: 0.1, y: 0.7,width: 0.25,height: 0.13), color: .red,
                           points: [CGPoint(x:0.1,y:0.7),CGPoint(x:0.2,y:0.83),CGPoint(x:0.35,y:0.7)])
        desk.applyNote(ink, on: page.id)
        let annotated = try desk.job().execute(to: f("签注.pdf")) { _,_ in }
        let doc = PDFDocument(url: annotated)!
        try expect(doc.string?.contains("填入文字") == true && doc.string?.contains("Private Example") == true, "文字标注保留可搜索正文")
        try expect(doc.pageCount == 2 && !(doc.page(at: 1)?.string?.contains("填入文字") ?? true), "只填指定页")
        desk.undo()
        try expect(desk.pages[0].notes.count == 1, "撤销手写笔迹")
        desk.redo()
        let moved = ink.moved(dx: 0.3, dy: 0.04)
        desk.applyNote(moved, on: page.id)
        try expect(desk.pages[0].notes.count == 2 && abs(desk.pages[0].notes[1].points[0].x - 0.4) < 0.001, "拖动笔迹")
        desk.rotate(page.id)
        let rotated = desk.pages[0].notes[0].box
        try expect(abs(rotated.minX - 0.52) < 0.0001 && abs(rotated.minY - 0.1) < 0.0001, "批注随原稿旋转")
        desk.undo()
        try expect(try Data(contentsOf: url) == source, "批注不改写原件")
        print("OK  form text, ink, note movement, undo, redo, rotation")
        desk.changeTool(.redact)
        try reject("不能在无选框时声称完成了遮盖") { _ = try desk.job() }
        let cover = PageNote(kind: .cover, box: CGRect(x: 0.03, y: 0.08, width: 0.8, height: 0.18))
        desk.applyNote(cover, on: page.id)
        desk.options.range = "2"
        try reject("所选页不包含遮盖区域时要拦截") { _ = try desk.job() }
        desk.options.range = "1"
        let target = try desk.job().execute(to: f("安全副本.pdf")) { _, _ in }
        func checkProof(_ target: URL) throws {
            let flat = PDFDocument(url: target)!
            try expect((flat.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "副本不应含有原文字层")
            try expect(flat.page(at:0)!.annotations.isEmpty, "副本不应含有可移除的遮盖层")
            let scratch = try Scratch()
            defer { scratch.clean() }
            let manifest = try PDFImages.index(target, in: scratch)
            try expect(manifest.pages.first?.images.count == 1, "仅嵌入已经遮盖过的平面图像")
            let image = try PDFEngine.preview(Sheet(source: target), maxPixels: 500)
            let bitmap = NSBitmapImageRep(data: image.tiffRepresentation!)!
            let dark = bitmap.colorAt(x: 170, y: 88)!.usingColorSpace(.deviceRGB)!
            let light = bitmap.colorAt(x: 210, y: 280)!.usingColorSpace(.deviceRGB)!
            try expect(dark.redComponent < 0.02 && light.greenComponent > 0.9, "实际像素变黑且没有影响邻近内容")
        }
        try checkProof(target)
        desk.changeTool(.organize)
        try checkProof(try desk.job().execute(to: f("切换后.pdf")) { _, _ in })
        let recovered = try TextEngine.text([desk.pages[0]])
        try expect(!recovered.lowercased().contains("private") && recovered.contains("Visible"), "OCR 不应读取遮盖前的正文")
        desk.changeTool(.extract)
        try reject("禁止切换到提取图片后获取遮盖前的数据") { _ = try desk.job().execute(to: f.root) { _, _ in } }
        print("OK  flattened covers, no underlying strings or movable objects, tool switching, OCR")
        let selection = CGRect(x: 0.1, y: 0.2, width: 0.7, height: 0.7)
        let surface = NoteSurface(size: CGSize(width: 300, height: 500), crop: selection)
        let box = surface.normalize(CGPoint(x: 150, y: 250))
        try expect(abs(box.x-0.45) < 1e-6 && abs(box.y-0.55) < 1e-6, "页面局部坐标映射")
        let input = NoteBrush(kind: .text, value: "公司留存")
        let sample = try surface.make(brush: input, points: [box])!
        try expect(sample.box.width > 0 && selection.contains(sample.box), "单击放置文字，确保位于绘制区域内")
        let covered = try surface.make(brush: NoteBrush(kind: .cover), points: [box, surface.normalize(.zero)])!
        let display = covered.displayBox(CGRect(origin:.zero,size:surface.size), crop:selection)
        try expect(abs(display.width - 150) < 1e-6 && abs(display.height - 250) < 1e-6, "反向拖动遮盖框")
        let empty = try surface.make(brush: NoteBrush(kind: .cover), points: [box])
        try expect(empty == nil, "单击不能误建遮盖框")
        print("OK  cropped drawing surface, text tap and reversed cover gesture")
    }
}
