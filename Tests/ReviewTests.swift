import PDFKit

enum ReviewTests {
    @MainActor static func run() async throws {
        let f = try TestFiles()
        let desk = Desk()
        defer { desk.cleanup(); f.clean() }
        let original = try SelectionTests.sample(f)
        let before = try Data(contentsOf:original)
        desk.load([original],as:.organize)
        try await BatchTests.wait(desk)
        guard let layer = try PageText(desk.pages[0]) else { throw DeskError("找不到测试文字") }
        desk.selection = layer.all
        desk.markSelection(.highlight)
        let combined = f("highlight.pdf")
        _ = try desk.job().execute(to:combined) { _,_ in }
        guard let output = PDFDocument(url:combined),
              let page = output.page(at:0), let first = page.annotations.first
        else { throw DeskError("高亮须在其他阅读器中可选取、可移除。") }
        try expect(page.annotations.count==1 && first.type=="Highlight","多行选择仅生成一条高亮批注")
        try expect(first.quadrilateralPoints?.count==12,"三行文字各有独立范围")
        try expect(first.shouldDisplay && first.shouldPrint,"批注可见且可打印")
        try expect(try PageText(Sheet(source:combined))?.all.text==layer.all.text,"批注不改变原文")
        try expect(try Data(contentsOf:original)==before && output.page(at:1)?.annotations.isEmpty==true,"原稿和第二页保持不变")
        print("OK  one standard PDF highlight with three separate quadrilaterals, original text intact")
        try verifyGeometry(f,original)
    }

    static func save(_ pages:[Sheet],_ file:URL) throws {
        try PDFEngine.export(pages,to:file,paper:.original,margin:0,join:.separate,gap:0)
    }
    static let comment = "核对数量 📝\n(1) /Contents，=2+2，< > & \\ /P"
    static func verifyGeometry(_ f:TestFiles,_ source:URL) throws {
        var sheet = Sheet(source:source)
        let focus = CGRect(x:0.06,y:0.08,width:0.16,height:0.08)
        sheet.notes = [.init(kind:.highlight,box:focus,color:.gold,comment:comment)]
        sheet.crop = .init(x:0.05,y:0.06,width:0.58,height:0.44)
        var pages = [Sheet]()
        for _ in 0..<4 {
            pages.append(sheet.duplicate())
            sheet.rotateClockwise()
        }
        let path=f("test rotations.pdf")
        try save(pages,path)
        let doc = try PDFEngine.openPDF(path)
        for (i,p) in pages.enumerated() {
            guard let page=doc.page(at:i), let a=page.annotations.first, let points=a.quadrilateralPoints
            else { throw DeskError("缺少旋转页的高亮范围") }
            try expect(page.annotations.count==1 && a.contents==comment,"中文、换行、表情和特殊字符原样保存 \(String(describing:a.contents))")
            let expected=CGRect(x:30,y:420,width:80,height:40)
            try expect(a.bounds.insetBy(dx:-0.001,dy:-0.001).contains(expected) &&
                       expected.insetBy(dx:-0.001,dy:-0.001).contains(a.bounds),"逆旋转坐标不变 \(i) \(a.bounds)")
            let m=page.transform(for:.cropBox)
            let rect=page.bounds(for:.cropBox).applying(m)
            let target=p.notes[0].displayBox(rect,crop:p.crop)
            let onScreen=a.bounds.applying(m)
            try expect(target.insetBy(dx:-0.01,dy:-0.01).contains(onScreen),"裁后预览与成品一致")
            try expect(points.count==4 && points.map(\.pointValue).allSatisfy {
                CGRect(origin:.zero,size:expected.size).insetBy(dx:-0.01,dy:-0.01).contains($0)
            },"PDFKit 相对坐标 \(points)")
        }
        var clipped=pages[0]
        clipped.crop=CGRect(x:0.11,y:0,width:0.5,height:0.2)
        try save([clipped],f("clipped.pdf"))
        let partial = try PDFEngine.openPDF(f("clipped.pdf"))
        let note = partial.page(at:0)?.annotations.first
        try expect(note?.bounds.minX==55 && (note?.contents ?? "").isEmpty,"有部分被裁掉的高亮不带批注文本")
        clipped.notes.append(.init(kind:.cover,box:clipped.crop))
        try save([clipped],f("private.pdf"))
        let flat = try PDFEngine.openPDF(f("private.pdf"))
        try expect(flat.page(at:0)?.annotations.isEmpty==true && flat.page(at:0)?.numberOfCharacters==0,"遮盖应清除所有可编辑批注")
        var mixed=pages[0]
        mixed.notes.append(.init(kind:.text,box:CGRect(x:0.3,y:0.22,width:0.23,height:0.1),color:.blue,value:"Checked"))
        try save([mixed],f("mixed.pdf"))
        let stamped=try PDFEngine.openPDF(f("mixed.pdf"))
        try expect(stamped.page(at:0)?.annotations.first?.contents==comment && stamped.string?.contains("Checked")==true,
                   "签注与可编辑高亮须同时保留")
        print("OK  four crop and rotation combinations, exact text comments, clipped comments, graphic signatures and opaque redaction")
    }
}
