import AppKit
import PDFKit

enum IllustrationTests {
    static func sample(_ f:TestFiles) throws -> URL {
        let ctx = CGContext(data:nil,width:160,height:80,bitsPerComponent:8,bytesPerRow:0,
                            space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
        for (rgb,x,y) in [(NSColor.red,0,40),(.green,80,40),(.blue,0,0),(.yellow,80,0)] {
            ctx.setFillColor(rgb.cgColor)
            ctx.fill(CGRect(x:x,y:y,width:80,height:40))
        }
        ctx.clear(CGRect(x:100,y:8,width:20,height:18))
        let art = ctx.makeImage()!
        return try f.pdf("图册.pdf",size:CGSize(width:640,height:460)) { page,_ in
            page.setFillColor(NSColor(srgbRed:0.91,green:0.85,blue:0.75,alpha:1).cgColor)
            page.fill(CGRect(x:0,y:0,width:640,height:460))
            BulkRewriteTests.stamp(page,"Before",395)
            page.draw(art,in:CGRect(x:50,y:210,width:240,height:120))
            page.saveGState()
            page.translateBy(x:560,y:250)
            page.scaleBy(x:-1,y:1)
            page.draw(art,in:CGRect(x:0,y:0,width:160,height:80))
            page.restoreGState()
            page.saveGState()
            page.translateBy(x:480,y:50)
            page.rotate(by:.pi/2)
            page.draw(art,in:CGRect(x:0,y:0,width:160,height:80))
            page.restoreGState()
            BulkRewriteTests.stamp(page,"After",80)
        }
    }
    static func corners(_ cg:CGImage) throws -> String {
        let data = NSBitmapImageRep(cgImage:cg)
        let dx = cg.width/8, dy = cg.height/8
        var result = ""
        for (x,y) in [(dx,dy),(cg.width-dx,dy),(cg.width-dx,cg.height-dy),(dx,cg.height-dy)] {
            guard let c = data.colorAt(x:x,y:y)?.usingColorSpace(.sRGB) else { throw DeskError("没有像素") }
            if c.alphaComponent < 0.1 { result += "-" }
            else if c.greenComponent > 0.65 && c.redComponent > 0.65 { result += "Y" }
            else if c.redComponent > 0.68 { result += "R" }
            else if c.greenComponent > 0.68 { result += "G" }
            else if c.blueComponent > 0.68 { result += "B" }
            else { result += "?" }
        }
        return result
    }
    @MainActor static func run() async throws {
        let f = try TestFiles()
        defer { f.clean() }
        let pdf = try sample(f)
        let sheet = try PDFEngine.load(pdf)[0]
        for turn in 0..<4 {
            var page = sheet
            page.turns = turn
            page.crop = CGRect(x:0.03,y:0.04,width:0.94,height:0.92)
            let layer = try EditableContent(page)
            let pictures = layer.items.filter { $0.text == nil }
            try expect(pictures.count == 3,"三次绘制应能分别选择")
            for (i,item) in pictures.enumerated() {
                let image = try layer.illustration(for:item.id)
                let swapped = (i == 2) != (turn%2 == 1)
                let expected = ["RGYB","GRBY","GYBR"][i]
                let pattern = String(expected.suffix(turn)+expected.dropLast(turn))
                let actual = try corners(image)
                try expect(image.width == (swapped ? 80:160) && image.height == (swapped ? 160:80) && actual == pattern,
                           "保持图像原始像素、方向和上下文 \(i)/\(turn) \(image.width)x\(image.height) \(actual) \(pattern)")
                if i == 0 && turn == 0 {
                    let pixels = NSBitmapImageRep(cgImage:image)
                    try expect((pixels.colorAt(x:110,y:60)?.alphaComponent ?? 1) < 0.05,"保留插图透明通道")
                }
            }
            try reject("不能把文字当作图片") { _ = try layer.illustration(for:layer.items[0].id) }
        }
        print("OK  select three instances of a transparent image, native pixels, mirror and rotation on four page orientations")
        let bytes = try Data(contentsOf:pdf)
        for turn in 0..<4 {
            var page = sheet
            page.turns = turn
            page.crop = CGRect(x:0.03,y:0.04,width:0.94,height:0.92)
            let layer = try EditableContent(page)
            let pictures = layer.items.filter { $0.text == nil }
            let target = pictures[0]
            let crop = CGRect(x:0,y:0,width:0.5,height:0.5)
            let edit = PictureEdit(crop:crop,opacity:0.55)
            let output = f("edited-\(turn).pdf")
            try layer.write(.illustration(edit),for:target.id,to:output)
            let new = try page.materialized(at:output)
            let after = try EditableContent(new)
            let remaining = after.items.filter { $0.text == nil }
            try expect(remaining.count == 3 && BulkRewriteTests.value(output)=="BeforeAfter","图片编辑不改文字和对象数量")
            let expected = CGRect(x:target.box.minX,y:target.box.minY,width:target.box.width/2,height:target.box.height/2)
            let placed = remaining[0].box
            try expect(abs(placed.minX-expected.minX)+abs(placed.minY-expected.minY)+abs(placed.width-expected.width)+abs(placed.height-expected.height) < 0.0003,
                       "保留裁出的左上角在页内原位 \(turn) \(placed) \(expected)")
            let result = try after.illustration(for:remaining[0].id)
            let color = ["R","B","Y","G"][turn]
            let actual = try corners(result)
            try expect(result.width == (turn%2==0 ? 80:40) && result.height == (turn%2==0 ? 40:80) &&
                       actual==String(repeating:color,count:4),"保留对的原像素 \(turn) \(actual)")
            let alpha = NSBitmapImageRep(cgImage:result).colorAt(x:5,y:5)?.alphaComponent ?? 0
            try expect(abs(alpha-0.55) < 0.01,"透明度 \(alpha)")
            for i in [1,2] {
                let old = try layer.illustration(for:pictures[i].id)
                let other = try after.illustration(for:remaining[i].id)
                try expect(try corners(old)==corners(other) && old.dataProvider?.data as Data? == other.dataProvider?.data as Data?,
                           "共享的原始插图不受影响")
            }
        }
        let layer = try EditableContent(sheet)
        let first = layer.items.first(where:{$0.text == nil})!
        for (x,y,pattern) in [(true,false,"GRBY"),(false,true,"BYGR"),(true,true,"YBRG")] {
            let out = f(pattern+".pdf")
            let edit = PictureEdit(flipX:x,flipY:y)
            try layer.write(.illustration(edit),for:first.id,to:out)
            let modified = try EditableContent(PDFEngine.load(out)[0])
            let image = try modified.illustration(for:modified.items.first(where:{$0.text == nil})!.id)
            try expect(try corners(image) == pattern,"镜像方向 \(pattern)")
        }
        let fail = f("rejected.pdf")
        for value in [PictureEdit(opacity:0),PictureEdit(opacity:.nan),PictureEdit(crop:CGRect(x:-0.1,y:0,width:1,height:1)),PictureEdit(crop:.zero)] {
            try reject("错误参数不得落盘") { try layer.write(.illustration(value),for:first.id,to:fail) }
        }
        try expect(!FileManager.default.fileExists(atPath:fail.path) && (try Data(contentsOf:pdf)) == bytes,"拒绝无效参数、保留原件")
        print("OK  native image crop at original position, shared resources, opacity, independent text and both mirror axes")
        let d = Desk(), board = NSPasteboard.withUniqueName()
        defer { d.cleanup(); board.releaseGlobally() }
        d.load([pdf],as:.edit)
        try await BatchTests.wait(d)
        await d.inspectContent(d.pages[0])
        let old = d.pages[0].id
        guard let prepared = d.content?.layer, let illustration = prepared.items.first(where:{$0.text == nil}) else {
            throw DeskError("没有插图")
        }
        d.content?.selected = illustration.id
        d.openIllustration(illustration,layer:prepared)
        try await BatchTests.wait(d)
        guard let draft = d.editPicture else { throw DeskError(d.error ?? "没有打开插图编辑") }
        try expect(draft.pixels == CGSize(width:160,height:80) && !d.canReceive,"原始像素和弹窗")
        let value = PictureEdit(crop:CGRect(x:0,y:0,width:1,height:0.5),flipX:true,opacity:0.8)
        d.editPicture?.edit = value
        d.copyIllustration(to:board)
        board.clearContents()
        board.setString("另一份稿件", forType: .string)
        try await BatchTests.wait(d)
        try expect(board.string(forType: .string) == "另一份稿件" && d.editPicture?.copied == false &&
                   d.editPicture?.issue?.contains("剪贴板") == true, "复制插图不能覆盖稍后拷贝的内容")
        d.copyIllustration(to:board)
        try await BatchTests.wait(d)
        guard let data = board.data(forType:.png), let bitmap = NSBitmapImageRep(data:data)?.cgImage else {
            throw DeskError(d.editPicture?.issue ?? "复制插图失败")
        }
        try expect(try corners(bitmap) == "GRRG" && bitmap.width == 160 && bitmap.height == 40 &&
                   d.editPicture?.id == draft.id && d.history.isEmpty,"只复制调整后的一张图，不提交页面修改")
        d.submitIllustration(draft,edit:value)
        try await BatchTests.wait(d)
        try expect(d.editPicture == nil && d.busy == nil && d.current?.id != old && d.history.count == 1 &&
                   d.content?.selection?.text == nil && d.content?.selection != nil,
                   "工作区应用图片编辑，保留所选图 \(d.editPicture?.issue ?? "")")
        d.undo()
        try expect(d.current?.id == old && d.history.count == 0,"撤销插图编辑")
        d.submitIllustration(draft,edit:value)
        try expect(d.busy == nil,"不接受过期弹窗")
        let beforeCopy = board.changeCount
        d.copyIllustration(to:board)
        try expect(d.busy == nil && board.changeCount == beforeCopy,"关闭后快捷键不得误改剪贴板")
        print("OK  isolated PNG copy to private pasteboard, apply, focus, undo and stale submission")
    }
}
