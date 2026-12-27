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
