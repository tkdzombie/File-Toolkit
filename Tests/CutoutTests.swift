import AppKit

enum CutoutTests {
    static func sample(_ url: URL) throws -> Sheet {
        let ctx = CGContext(data:nil,width:800,height:640,bitsPerComponent:8,bytesPerRow:0,
                            space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.setFillColor(red:0.985,green:0.986,blue:0.983,alpha:1)
        ctx.fill(CGRect(x:0,y:0,width:800,height:640))
        ctx.setFillColor(red:0.76,green:0.08,blue:0.18,alpha:1)
        ctx.fillEllipse(in:CGRect(x:230,y:130,width:340,height:340))
        ctx.setLineWidth(32)
        ctx.setLineCap(.round)
        ctx.setStrokeColor(red:0.07,green:0.12,blue:0.16,alpha:1)
        ctx.move(to:CGPoint(x:400,y:464));ctx.addLine(to:CGPoint(x:380,y:535));ctx.strokePath()
        ctx.setFillColor(red:0.12,green:0.55,blue:0.25,alpha:1)
        ctx.fillEllipse(in:CGRect(x:385,y:495,width:155,height:68))
        try NSBitmapImageRep(cgImage:ctx.makeImage()!).representation(using:.png,properties:[:])!.write(to:url)
        return Sheet(source:url)
    }
    @MainActor static func run() throws {
        let f = try TestFiles()
        defer { f.clean() }
        let page = try sample(f("插画.png"))
        let desk = Desk()
        defer { desk.cleanup() }
        desk.pages = [page]; desk.selected = page.id
        desk.changeTool(.cutout)
        desk.options.cutout.mode = .paper
        @MainActor func render(_ name:String) throws -> NSBitmapImageRep {
            let url = try desk.job().execute(to:f(name+".png")) { _,_ in }
            return NSBitmapImageRep(data:try Data(contentsOf:url))!
        }
        let clean = try render("去白底")
        try expect(clean.colorAt(x:30,y:30)!.alphaComponent < 0.01, "米白纸张未去除")
        let center = clean.colorAt(x:400,y:340)!.usingColorSpace(.sRGB)!
        try expect(center.alphaComponent > 0.85 && center.redComponent > 0.6 && center.blueComponent < 0.25, "红色主体丢失 \(center)")
        let mark = MaskStroke(keep:false,width:0.08,points:[.init(x:0.43,y:0.36),.init(x:0.57,y:0.36)])
        desk.paintMask(mark,on:page.id)
        let erased = try render("移除")
        try expect(erased.colorAt(x:400,y:230)!.alphaComponent == 0 && erased.colorAt(x:400,y:410)!.alphaComponent > 0.8,
                   "画笔擦错位置")
        desk.paintMask(MaskStroke(keep:true,width:0.05,points:[.init(x:0.5,y:0.36)]),on:page.id)
        let restored = try render("保留")
        try expect(restored.colorAt(x:400,y:230)!.alphaComponent > 0.99 && restored.colorAt(x:360,y:230)!.alphaComponent < 0.1,
                   "局部恢复只应作用于笔迹范围")
        desk.undo()
        try expect(desk.pages[0].maskEdits.count == 1, "画笔撤销")
        desk.options.cutout.background = .blue
        let background = try render("换背景")
        let pixel = background.colorAt(x:20,y:20)!.usingColorSpace(.sRGB)!
        try expect(pixel.alphaComponent == 1 && pixel.blueComponent > 0.72 && pixel.redComponent < 0.38,"更换底色失败")
        desk.setCrop(CGRect(x:0,y:0,width:0.5,height:0.85),for:page.id)
        try expect(desk.current?.maskEdits.isEmpty == true, "改动裁剪后丢弃过期笔迹")
        print("OK  background removal, colour preservation, restore/erase coordinates, undo and background fill")
        desk.undo();desk.undo()
        desk.options.cutout = CutoutOptions()
        let subject = try render("主体")
        try expect(subject.colorAt(x:20,y:20)!.alphaComponent < 0.2 && subject.colorAt(x:400,y:310)!.alphaComponent > 0.85,
                   "本机主体识别无法区分前景和背景")
        print("OK  Vision foreground segmentation on synthetic artwork")
    }
}
