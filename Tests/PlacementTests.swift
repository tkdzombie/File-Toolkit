import AppKit
import PDFKit

enum PlacementTests {
    /// Two levels of shared Form XObjects. Both copies on each spread point
    /// to the same indirect object. Edits must affect only the chosen use.
    static func pair(_ input:URL,into target:URL,scale:Double=1) throws {
        let work=try Scratch()
        defer { work.clean() }
        let plan=work.url("layout")
        let original=try PDFEngine.load(input)[0]
        let pdf=work.url("source.pdf")
        try LocalPDF.assemble([original,original.duplicate()],to:pdf)
        let size=try PDFEngine.dimensions(original)
        let width=size.width*scale,height=size.height*scale
        let body="""
        1
        \(2*width+60) \(height+40) 2
        0 20 20 \(width) \(height) 0
        0 \(width+40) 20 \(width) \(height) 0

        """
        try body.write(to:plan,atomically:false,encoding:.utf8)
        try LocalPDF.run([pdf.path,plan.path,target.path],helper:.composer,strict:true)
    }

    static func sample(_ original:URL,_ spread:URL,_ four:URL) throws {
        try ContentEditingTests.sample(original)
        try pair(original,into:spread)
        try pair(spread,into:four,scale:0.5)
    }
    static func export(_ source:URL,into folder:URL) throws {
        func path(_ name:String) -> URL { folder.appendingPathComponent(name+".pdf") }
        try pair(source,into:path("placed-pair"))
        try pair(path("placed-pair"),into:path("placed"),scale:0.5)
        let layer=try EditableContent(Sheet(source:path("placed")))
        let titles=layer.items.filter { $0.text=="材料清单" }
        let images=layer.items.filter { $0.text==nil }
        guard titles.count==4,images.count==4 else { throw DeskError("缺少拼版内容") }
        try layer.write(.text("采购清单",.original),for:titles[1].id,to:path("placed-title"))
        try layer.write(.illustration(.init(flipX:true)),for:images[2].id,to:path("placed-art"))
        try layer.write(replacements:[titles[0].id:"库房清单",titles[3].id:"发货确认"],to:path("placed-batch"))
    }
    static func run() throws {
        let f=try TestFiles()
        defer { f.clean() }
        let original=f("原页.pdf"),spread=f("左右.pdf"),four=f("四联.pdf")
        try sample(original,spread,four)
        let untouched=try Data(contentsOf:four)
        let editor=try EditableContent(Sheet(source:four))
        let titles=editor.items.filter { $0.text=="材料清单" }
        let art=editor.items.filter { $0.text==nil }
        try expect(titles.count==4 && art.count==4,"编辑器应该定位四份相同的拼版文字和插图，读到了 \(titles.count) 处标题与 \(art.count) 张图")
        try expect(Set(editor.items.map(\.id)).count==editor.items.count,"每次放置都有唯一地址")
        try expect(titles.map(\.box.minX)==titles.map(\.box.minX).sorted() && titles[0].box.maxX<0.25 &&
                   titles[2].box.minX>0.5 && art[3].box.minX>0.8,"两级拼版坐标映射正确")
        for item in titles+art {
            try expect(editor.pick(CGPoint(x:item.box.midX,y:item.box.midY))?.id==item.id,"点选实际放置位置")
        }
        let result=f("改标题.pdf")
        try editor.write(.text("采购清单",.original),for:titles[1].id,to:result)
        let next=try EditableContent(Sheet(source:result))
        let labels=next.items.compactMap(\.text).filter { $0.hasSuffix("清单") }
        try expect(labels==["材料清单","采购清单","材料清单","材料清单"],"只改第二联的原文字层 \(labels)")
        let after=try PDFEngine.openPDF(result)
        try expect(after.string?.filter({ !$0.isWhitespace }).components(separatedBy:"材料清单").count==4,"其他三份文字可提取")
        let batched=f("多个改动.pdf")
        try editor.write(replacements:[titles[0].id:"发货凭证",titles[2].id:"核对留存"],to:batched)
        let batch=try EditableContent(Sheet(source:batched))
        try expect(batch.items.compactMap(\.text).filter { $0.contains("清单") || $0.contains("凭证") || $0.contains("留存") }
            == ["发货凭证","材料清单","核对留存","材料清单"],"跨两次放置的批量替换互不影响")
        let erased=f("删图.pdf")
        try editor.write(.remove,for:art[3].id,to:erased)
        let reduced=try EditableContent(Sheet(source:erased))
        try expect(reduced.items.filter({ $0.text==nil }).count==3,"仅删除右侧图片")
        let moved=f("移图.pdf")
        try editor.write(.transform(dx:-0.02,dy:0.03,scale:0.9,turns:0),for:art[0].id,to:moved)
        let repositioned=try EditableContent(Sheet(source:moved))
        let pics=repositioned.items.filter { $0.text==nil }
        try expect(pics.count==4 && abs(pics[0].box.midX-art[0].box.midX+0.02)<0.0001 &&
                   abs(pics[1].box.midX-art[1].box.midX)<0.0001,"按页面比例移动单个实例")
        try expect(try Data(contentsOf:four)==untouched,"不写原件")
        print("OK  shared forms at two levels, relative bounds, independent text, batch, removal and movement")
        try checkArtwork(f,editor,art)
        try checkMatrices(f)
        try clipping(f)
        try obscured(f)
        let (before,afterProof)=try editor.proofOmitting([titles[0],titles[2]])
        try expect(before.width==afterProof.width && before.height==afterProof.height,
                   "跨拼版小格同时核对文字")
        print("OK  hidden text skipped and multiple placements omitted in a single table proof")
    }
    static func obscured(_ f:TestFiles) throws {
        let url=f("白色遮挡.pdf")
        try form(url,stream:labels+"\nq 1 1 1 rg 0 0 190 65 re f Q")
        for turns in 0...3 {
            var page=Sheet(source:url)
            page.turns=turns
            let editor=try EditableContent(page)
            let read=editor.items.compactMap(\.text)
            try expect(read==["Outside 91","Amount 42","Amount 42"],"不显示已被遮住的表组文字 \(read)")
            let clean=f("可见文字\(turns).pdf")
            try editor.write(.text("Amount 62",.original),for:editor.items[1].id,to:clean)
            let checked=try EditableContent(Sheet(source:clean))
            try expect(checked.items.compactMap(\.text)==["Outside 91","Amount 62","Amount 42"],
                       "修改后可见性校对")
        }
    }

    static func form(_ url:URL,stream:String,box:String="0 0 200 140",matrix:String="1.25 0 0 1.25 10 5",
                     placements:String="q 1 0 0 1 20 190 cm /Panel Do Q q 1 0 0 1 320 190 cm /Panel Do Q",extra:String="") throws {
        func object(_ attrs:String,_ bytes:String) -> String {
            "<< \(attrs) /Length \(bytes.utf8.count) >>\nstream\n\(bytes)\nendstream"
        }
        let font="/Font << /F1 4 0 R >>"
        let body="BT /F1 18 Tf 32 44 Td (Outside 91) Tj ET\n\(placements)"
        let dict="/Type /XObject /Subtype /Form /FormType 1 /Resources << \(font) >> /BBox [\(box)] /Matrix [\(matrix)] \(extra)"
        try FormTests.writePDF([
            "<< /Type /Catalog /Pages 2 0 R >>",
            "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 600 400] /Contents 5 0 R /Resources << \(font) /XObject << /Panel 6 0 R >> >> >>",
            "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>",
            object("",body),object(dict,stream)
        ],to:url)
    }
    static let labels="BT /F1 16 Tf 24 92 Td (Amount 42) Tj ET\nBT /F1 16 Tf 24 40 Td (Rate 12) Tj ET"

    static func checkMatrices(_ f:TestFiles) throws {
        let source=f("缩放表组.pdf")
        try form(source,stream:labels,extra:"/Group << /S /Transparency /I true >>")
        for turn in 0...3 {
            var sheet=Sheet(source:source)
            sheet.turns=turn
            sheet.crop=CGRect(x:0.02,y:0.03,width:0.96,height:0.94)
            let editor=try EditableContent(sheet)
            let money=editor.items.filter { $0.text=="Amount 42" }
            try expect(money.count==2 && money[0].container != money[1].container,"同一个名字使用两次分别识别")
            try expect(abs(money[0].baseline.x-60)<0.01 && abs(money[0].baseline.y-310)<0.01 &&
                       abs(money[1].baseline.x-360)<0.01 && abs(money[1].pointSize-20)<0.01,"包含表组自身变换")
            let target=f("缩放修订\(turn).pdf")
            try editor.write(.text("Amount 53",.blue),for:money[0].id,to:target)
            let r=try EditableContent(Sheet(source:target))
            try expect(r.items.compactMap(\.text)==["Outside 91","Amount 53","Rate 12","Amount 42","Rate 12"],
                       "同一页的两次调用独立修改")
        }
        let rotated=f("表组旋转.pdf")
        try form(rotated,stream:labels,matrix:"0 1 -1 0 140 0")
        let art=try EditableContent(Sheet(source:rotated))
        guard let rate=art.items.last(where:{ $0.text=="Rate 12" }) else { throw DeskError("旋转的原始文字缺失") }
        try expect(abs(rate.angle - .pi/2)<0.001 && rate.sourceBox.height>rate.sourceBox.width,"旋转方向")
        try art.write(.text("Rate 25",.original),for:rate.id,to:f("旋转修改.pdf"))
        print("OK  repeated resource name, own matrix, transparency group, form and page rotation, crop")
    }

    static func clipping(_ f:TestFiles) throws {
        let cases:[(String,String,String)] = [
            ("外层","q 30 282 250 82 re W n 1 0 0 1 20 190 cm /Panel Do Q",labels),
            ("内部","q 1 0 0 1 20 190 cm /Panel Do Q","q 0 75 200 65 re W* n\n"+labels+"\nQ"),
            ("负宽","q 280 364 -250 -82 re W n 1 0 0 1 20 190 cm /Panel Do Q",labels)]
        for (key,placement,body) in cases {
            let url=f(key+".pdf")
            try form(url,stream:body,placements:placement)
            let page=try EditableContent(Sheet(source:url))
            let readable=page.items.compactMap(\.text)
            try expect(readable==["Outside 91","Amount 42"],"\(key)的裁切区外文字不能出现在编辑列表 \(readable)")
            guard let item=page.items.last else { throw DeskError("没有有效内容") }
            try expect(item.limit.maxY<0.32,"边界以实际裁剪区为准")
            try reject("不可将文字移到裁切区以外") {
                _=try page.transformed(item,dx:0,dy:0.13,scale:1,turns:0)
            }
            try page.write(.text("Amount 11",.red),for:item.id,to:f(key+"-改.pdf"))
        }
        let cases2=[
            ("多边形","q 24 271 m 280 271 l 130 360 l h W n 1 0 0 1 20 190 cm /Panel Do Q",labels),
            ("可选层","/OC /LayerA BDC q 1 0 0 1 20 190 cm /Panel Do Q EMC",labels),
            ("轮廓","q 1 0 0 1 20 190 cm /Panel Do Q","q 1 2 m 0 140 l 200 140 l h W n\n"+labels+"\nQ")]
        for (name,placement,body) in cases2 {
            let file=f(name+".pdf")
            try form(file,stream:body,placements:placement)
            try expect(try EditableContent(Sheet(source:file)).items.compactMap(\.text)==["Outside 91"],
                       name+"不能确认可见性时只允许修改外侧的标题")
        }
        print("OK  parent, local, inverted, nonrectangular and optional form clips")
    }
    static func checkArtwork(_ f:TestFiles,_ editor:EditableContent,_ images:[EditableContent.Item]) throws {
        let item=images[1]
        let original=try editor.illustration(for:item.id)
        try expect(original.width==110 && original.height==70,"沿嵌套资源路径读取这一次使用的原图")
        let flipped=f("翻转插图.pdf")
        try editor.write(.illustration(.init(flipX:true)),for:item.id,to:flipped)
        let updated=try EditableContent(Sheet(source:flipped))
        let revised=updated.items.filter { $0.text==nil }
        try expect(revised.count==4,"翻转后仍可编辑")
        for (i,art) in revised.enumerated() {
            let adjusted=try updated.illustration(for:art.id)
            let rep=NSBitmapImageRep(cgImage:adjusted)
            guard let left=rep.colorAt(x:6,y:62)?.usingColorSpace(.deviceRGB)?.redComponent,
                  let right=rep.colorAt(x:103,y:62)?.usingColorSpace(.deviceRGB)?.redComponent
            else { throw DeskError("读取插图像素失败") }
            try expect(i==1 ? left>0.8 && right<0.1 : left<0.1 && right>0.8,"读取第 \(i+1) 份插图的方向与黑点")
        }
        let far=item.moved(dx:1,dy:0)
        try expect(far.maxX<0.5 && far.minX>=item.box.minX,"拼版内拖动不可越过本格边界")
        try reject("即使未超出整页也不能移出这一格") {
            _=try editor.transformed(item,dx:0.1,dy:0,scale:1,turns:0)
        }
        print("OK  native image path, per-instance flip and movement bounded by the containing panel")
    }
}
