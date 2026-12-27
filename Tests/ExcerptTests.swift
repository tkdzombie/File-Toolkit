import PDFKit

enum ExcerptTests {
    static func hidden(_ f:TestFiles) throws -> URL {
        try f.pdf("多层.pdf",size:CGSize(width:500,height:500)) { ctx,_ in
            func label(_ text:String,_ x:CGFloat,_ y:CGFloat) {
                ctx.textPosition = CGPoint(x:x,y:y)
                CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string:text,attributes:[
                    .font:NSFont.monospacedSystemFont(ofSize:20,weight:.regular)])),ctx)
            }
            label("Covered",40,435)
            ctx.setFillColor(NSColor.white.cgColor)
            ctx.fill(CGRect(x:22,y:410,width:151,height:63))
            label("PUBLIC",185,435)
            label("Alpha",40,300)
            label("do not include",140,300)
            label("Bravo",40,80)
        }
    }
    static func run() throws {
        let f = try TestFiles()
        defer { f.clean() }
        let source = try hidden(f)
        let first = CGRect(x:0.04,y:0.08,width:0.54,height:0.08)
        let second = CGRect(x:0.07,y:0.36,width:0.15,height:0.07)
        let last = CGRect(x:0.07,y:0.80,width:0.15,height:0.07)
        var page=Sheet(source:source)
        try expect(try PageText(page)?.all.text.contains("Covered")==true,"测试原文件含看不见的旧字")
        let top=PageNote(kind:.underline,box:first,color:.blue,comment:"改这里")
        let pair=PageNote(kind:.highlight,box:second.union(last),color:.gold,lines:[second,last],comment:"=2+2")
        page.notes=[pair,top]
        var copies=[Sheet]()
        for _ in 0..<4 {
            copies.append(page.duplicate())
            page.rotateClockwise()
        }
        func check(_ sheet:Sheet) throws {
            let items=try Excerpt.read(sheet)
            try expect(items.count==2,"可见标注 \(items.count)")
            let a=items.first { $0.comment=="改这里" }, b=items.first { $0.comment=="=2+2" }
            try expect(a?.quote=="PUBLIC","白块下面的字不能出现在摘录里 \(String(describing:a?.quote))")
            try expect(b?.quote=="Alpha\nBravo" && b?.regions.count==2,"分段取字不能带出框外或行间内容 \(String(describing:b?.quote))")
        }
        for p in copies { try check(p) }
        let exported=f("已标注.pdf")
        try ReviewTests.save(copies,exported)
        var result=try PDFEngine.load(exported)
        for p in result { try check(p) }
        result[0].crop=CGRect(x:0.03,y:0.02,width:0.8,height:0.48)
        let cropped=try Excerpt.read(result[0])
        try expect(cropped.count==1 && cropped[0].comment=="改这里","剔除部分被裁的批注和文字")
        result[1].notes.append(.init(kind:.cover,box:Sheet.full))
        try expect(try Excerpt.read(result[1]).isEmpty,"遮盖后的工作区不回读原稿批注")
        print("OK  existing and new annotations, four orientations, visible glyphs only, clipped review and covered pages")
        let overlap=try f.pdf("覆盖替换.pdf",size:CGSize(width:500,height:500)) { ctx,_ in
            for line in ["SECRET","PUBLIC"] {
                ctx.setFillColor(NSColor.white.cgColor)
                ctx.fill(CGRect(x:20,y:390,width:152,height:80))
                BulkRewriteTests.stamp(ctx,line,420)
            }
        }
        var layered=Sheet(source:overlap)
        layered.notes=[PageNote(kind:.highlight,box:first)]
        let selected=try Excerpt.read(layered)
        try expect(selected.count==1 && ["","PUBLIC"].contains(selected[0].quote),"同一位置重写后不得读出旧内容 \(selected.first?.quote ?? "")")
        print("OK  fully overlapping old and new text is not quoted as one string")
        let added=try annotated(f)
        let manual=try Excerpt.read(Sheet(source:added))
        try expect(manual.count==2 && manual[0].comment=="=2+2" && manual[1].comment=="独立批注" &&
                   manual[1].author=="审阅人 A" && manual[1].quote.isEmpty,
                   "便笺和高亮备注可导出，不导出链接和隐藏内容 \(manual.map(\.comment))")
        print("OK  visible notes with authors, hidden notes and links excluded")
    }

    static func annotated(_ f:TestFiles) throws -> URL {
        let original=try SelectionTests.sample(f)
        let doc=try PDFEngine.openPDF(original)
        guard let p=doc.page(at:0) else { throw DeskError("未打开测试稿") }
        let clip=PDFAnnotation(bounds:.init(x:40,y:430,width:61,height:25),forType:.highlight,withProperties:nil)
        clip.contents="=2+2"
        clip.userName="校对组"
        clip.color = .yellow
        p.addAnnotation(clip)
        let msg=PDFAnnotation(bounds:.init(x:165,y:195,width:24,height:24),forType:.text,withProperties:nil)
        msg.contents="独立批注"
        msg.userName="审阅人 A"
        p.addAnnotation(msg)
        let skip=PDFAnnotation(bounds:.init(x:36,y:270,width:25,height:25),forType:.text,withProperties:nil)
        skip.contents="隐藏内容"
        skip.userName="样本"
        skip.shouldDisplay=false
        p.addAnnotation(skip)
        let link=PDFAnnotation(bounds:.init(x:70,y:84,width:90,height:23),forType:.link,withProperties:nil)
        link.contents="链接不作为批注"
        link.userName="样本"
        link.url=URL(string:"https://example.com/")
        p.addAnnotation(link)
        let output=f("读者标记.pdf")
        guard doc.write(to:output) else { throw DeskError("写出测试批注失败") }
        return output
    }
}
