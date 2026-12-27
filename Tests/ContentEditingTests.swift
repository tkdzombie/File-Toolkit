import AppKit
import CoreText
import PDFKit

enum ContentEditingTests {
    static func sample(_ url:URL) throws {
        var frame = CGRect(x:0,y:0,width:520,height:390)
        let pdf = CGContext(url as CFURL,mediaBox:&frame,nil)!
        pdf.beginPDFPage(nil)
        pdf.setFillColor(CGColor(red:0.87,green:0.94,blue:1,alpha:1))
        pdf.fill(frame)
        for (label,y) in [("Project 2026",314),("材料清单",237),("Keep 156",64)] {
            pdf.textPosition = CGPoint(x:62,y:y)
            let line = NSAttributedString(string:label,attributes:[.font:NSFont.systemFont(ofSize:29),
                .foregroundColor:NSColor(srgbRed:0.15,green:0.19,blue:0.4,alpha:1)])
            CTLineDraw(CTLineCreateWithAttributedString(line),pdf)
        }
        let art = CGContext(data:nil,width:110,height:70,bitsPerComponent:8,bytesPerRow:0,
                            space:CGColorSpaceCreateDeviceRGB(), bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue)!
        art.setFillColor(NSColor.red.cgColor)
        art.fill(CGRect(x:0,y:0,width:110,height:70))
        art.setFillColor(NSColor.black.cgColor)
        art.fill(CGRect(x:0,y:0,width:16,height:18))
        pdf.draw(art.makeImage()!,in:CGRect(x:330,y:130,width:110,height:70))
        pdf.endPDFPage()
        pdf.closePDF()
    }

    static func run() throws {
        let f = try TestFiles()
        defer { f.clean() }
        let input = f("demo.pdf")
        try sample(input)
        let original = try Data(contentsOf:input)
        let sheet = try PDFEngine.load(input)[0]
        let layer = try EditableContent(sheet)
        guard let title = layer.items.first(where:{$0.text == "材料清单"}),
              let label = layer.items.first(where:{$0.text == "Project 2026"}),
              let image = layer.items.first(where:{$0.text == nil}) else {
            throw DeskError("未找到文字或图片 \(layer.items.map { $0.text ?? "图" })")
        }
        try expect(abs(image.box.minX - 330/520.0) < 0.001 && abs(image.box.minY - 190/390.0) < 0.001,
                   "图像位置换算错误")
        let one = f("改字.pdf")
        try layer.write(.text("采购明细",.original),for:title.id,to:one)
        try LocalPDF.run(["--check",one.path],strict:true)
        let result = try EditableContent(PDFEngine.load(one)[0])
        let words = result.items.compactMap(\.text).joined()
        try expect(words == "Project 2026采购明细Keep 156","新文字必须保留提取顺序 \(words)")
        try expect(words.contains("采购明细") && !words.contains("材料清单") && words.contains("Project 2026") &&
                   words.contains("Keep 156"),"可继续编辑，其他字不变 \(words)")
        let doc = PDFDocument(url:one)!
        try expect(doc.string?.contains("采购明细") == true && doc.string?.contains("材料清单") == false,
                   "新文字可选择，原文字从页面内容移除")
        let removed = f("删字.pdf")
        try layer.write(.remove,for:label.id,to:removed)
        let rest = PDFDocument(url:removed)?.string ?? ""
        try expect(rest.contains("Keep 156") && !rest.contains("Project"),"删除单个文字对象")
        let moved = f("挪图.pdf")
        try layer.write(.transform(dx:-50/520.0,dy:18/390.0,scale:1,turns:0),for:image.id,to:moved)
        let edited = try EditableContent(PDFEngine.load(moved)[0])
        guard let after = edited.items.first(where:{$0.text == nil}) else { throw DeskError("原图丢失") }
        try expect(abs(after.box.minX - 280/520.0) < 0.001 && abs(after.box.minY - 208/390.0) < 0.001,"移动原图")
        try expect(try Data(contentsOf:input) == original,"不得修改原件")
        print("OK  original text objects, CJK substitution, move image, remove without masking, preserved other text")
        let canvas = CGContext(data:nil,width:100,height:100,bitsPerComponent:8,bytesPerRow:0,
                              space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
        canvas.setFillColor(NSColor.green.cgColor)
        canvas.fillEllipse(in:CGRect(x:0,y:0,width:100,height:100))
        let logo = NSBitmapImageRep(cgImage:canvas.makeImage()!).representation(using:.png,properties:[:])!
        for turns in 0..<4 {
            var source = sheet
            source.turns = turns
            source.crop = CGRect(x:0.08,y:0.08,width:0.84,height:0.84)
            let layer = try EditableContent(source)
            guard let image = layer.items.first(where:{$0.text == nil}),
                  let text = layer.items.first(where:{$0.text == "材料清单"}) else {throw DeskError("找不到目标对象")}
            let marker = CGPoint(x:image.box.midX,y:image.box.midY)
            try expect(layer.pick(marker)?.id == image.id,"旋转后的坐标应点中图片")
            let a = f("旋转换图\(turns).pdf")
            try layer.write(.image(logo),for:image.id,to:a)
            let b = f("旋转改字\(turns).pdf")
            try layer.write(.text("测试编号",.red),for:text.id,to:b)
            let c = f("色块变换\(turns).pdf")
            try layer.write(.transform(dx:0.01,dy:0.01,scale:0.75,turns:1),for:image.id,to:c)
            var updated = Sheet(source:a)
            updated.crop = source.crop
            let after = try EditableContent(updated)
            guard let placed = after.items.first(where:{$0.text == nil}) else { throw DeskError("未保留替换图片") }
            try expect(abs(placed.box.midX-marker.x)+abs(placed.box.midY-marker.y) < 0.001,"保持替换中心点")
            let preview = try PDFEngine.preview(updated,maxPixels:700)
            let pixels = NSBitmapImageRep(data:preview.tiffRepresentation!)!
            let pixel = pixels.colorAt(x:Int(marker.x*CGFloat(pixels.pixelsWide)),y:Int(marker.y*CGFloat(pixels.pixelsHigh)))!.usingColorSpace(.deviceRGB)!
            try expect(pixel.greenComponent > 0.8 && pixel.redComponent < 0.35,"原位应为新图片的绿色")
            try expect(PDFDocument(url:b)?.string?.contains("测试编号") == true,"旋转后文字可读")
        }
        try reject("禁止覆盖源文件") { try layer.write(.remove,for:title.id,to:input) }
        let missing = f("不应写入.pdf")
        try reject("图片不可作为文字修改") { try layer.write(.text("X",.blue),for:image.id,to:missing) }
        try reject("防止移动到页面外") { try layer.write(.transform(dx:4,dy:2,scale:1,turns:0),for:image.id,to:missing) }
        try reject("禁止插入不完整图片") { try layer.write(.image(Data([0,4,6])),for:image.id,to:missing) }
        try reject("不可删除失效对象") { try layer.write(.remove,for:999,to:missing) }
        var clipped = sheet
        clipped.crop = CGRect(x:0,y:0,width:0.7,height:1)
        try expect(try EditableContent(clipped).items.allSatisfy{$0.text != nil},"不要暴露部分裁去的对象")
        try Data("changed".utf8).write(to:input)
        try reject("原件更换后拒绝处理") { try layer.write(.remove,for:title.id,to:missing) }
        try expect(try FileStamp(missing) == nil,"无效编辑不能生成副本")
        print("OK  trimmed selection, four rotations, alpha image replacement, clipping, stale input and bad edits")
    }
}
