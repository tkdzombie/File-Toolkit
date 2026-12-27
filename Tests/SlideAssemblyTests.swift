import Foundation

enum SlideAssemblyTests {
    static func sample(_ folder:URL) throws -> [URL] {
        let f=try TestFiles()
        defer { f.clean() }
        return try ["Orders","Totals"].map { label in
            let pdf=try f.pdf(label+".pdf",pages:2,size:.init(width:480,height:270))
            let output=folder.appendingPathComponent(label+".pptx")
            try OfficeWriter.slides(PDFEngine.load(pdf),to:output,editable:true)
            return output
        }
    }

    static func exportProofs(in folder:URL) throws {
        let dir=folder.appendingPathComponent("slide-assembly")
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:false)
        let inputs=try sample(dir)
        let deck=dir.appendingPathComponent("combined.pptx")
        try OfficeAssembly.merge(inputs,to:deck)
        let output=try OfficeAssembly.split(deck,by:.every(2),into:dir.appendingPathComponent("parts"))
        try WordConverter.convert((inputs+[deck]+output).map {
            WordConverter.Conversion(source:$0,target:$0.deletingPathExtension().appendingPathExtension("pdf"))
        })
    }

    static func run() throws {
        let axes=try PartXML.parse(Data("""
        <c:plotArea xmlns:c="http://schemas.openxmlformats.org/drawingml/2006/chart">
          <c:barChart><c:axId val="-2068027336"/><c:axId val="-2113994440"/></c:barChart>
          <c:catAx><c:axId val="-2068027336"/><c:crossAx val="-2113994440"/></c:catAx>
          <c:valAx><c:axId val="-2113994440"/><c:crossAx val="-2068027336"/></c:valAx>
          <c:valAx><c:axId val="1"/></c:valAx>
        </c:plotArea>
        """.utf8))
        OfficeResources.normalizeAxes(axes)
        try expect(axes.descendants("c:axId").compactMap { $0["val"] }==["2","3","2","3","1"] &&
                   axes.descendants("c:crossAx").compactMap { $0["val"] }==["3","2"],
                   "图表坐标轴引用使用不冲突的小正整数，避免多余网格线")
        let f=try TestFiles()
        defer { f.clean() }
        let pair=try sample(f.root)
        let original=try pair.map { try Data(contentsOf:$0) }
        let target=f("merged.pptx")
        try OfficeAssembly.merge(pair,to:target)
        let source=try OfficeSource(target)
        let doc=try source.xml(source.main)
        let ids=doc.descendants("p:sldId").compactMap { $0["id"] }
        let masters=doc.descendants("p:sldMasterId").compactMap { $0["id"] }
        try expect(ids.count==4 && Set(ids).count==4 && ids.allSatisfy { Int($0) ?? 0 >= 256 },"合并稿的幻灯片引用必须唯一")
        try expect(masters.count==2 && Set(masters).count==2,"保留各自的幻灯片母版")
        try expect(try source.parts.connectedImages().count==4,"四页图片全部有引用")
        let groups=try OfficeAssembly.split(target,by:.ranges("4，1-2"),into:f("parts"))
        try expect(groups.count==2,"按指定范围与顺序导出")
        for (i,group) in groups.enumerated() {
            let p=try OfficeSource(group)
            let content=try p.xml(p.main)
            let slides=p.package.names.filter { $0.hasPrefix("ppt/slides/slide") && $0.hasSuffix(".xml") }
            try expect(try slides.count==i+1 && p.parts.connectedImages().count==i+1 &&
                       content.descendants("p:sldMasterId").count==1,"拆分不夹带其他幻灯片、母版和图片")
            let text=try slides.flatMap { try p.xml($0).descendants("a:t").map(\.text) }.joined()
            try expect(text.contains(i==0 ? "Totals":"Orders") && !text.contains(i==0 ? "Orders":"Totals"),"可编辑文本与原始范围对应 \(text)")
        }
        let every=try OfficeAssembly.split(target,by:.every(3),into:f("by-three"))
        let disjoint=try OfficeAssembly.split(target,by:.ranges("4+1,2-3"),into:f("disjoint"))
        let chosen=try OfficeSource(disjoint[0])
        try expect(try disjoint[0].lastPathComponent.contains("4+1") &&
                   chosen.xml("ppt/slides/slide1.xml").descendants("a:t").map(\.text).joined().contains("Totals") &&
                   chosen.xml("ppt/slides/slide2.xml").descendants("a:t").map(\.text).joined().contains("Orders"),
                   "不连续幻灯片按指定顺序组合，名称显示实际范围")
        try expect(try every.count==2 && OfficeParts(every[0]).images.count==3 && OfficeParts(every[1]).images.count==1,"每三页一份，尾页正确")
        try reject("范围越界") { _=try OfficeAssembly.split(target,by:.ranges("0,5"),into:f("bad")) }
        try reject("相交范围") { _=try OfficeAssembly.split(target,by:.ranges("2-3,1-2"),into:f("overlap")) }
        try reject("无效步长") { _=try OfficeAssembly.split(target,by:.every(0),into:f("none")) }
        try expect(try pair.map { try Data(contentsOf:$0) }==original,"保留演示稿原件")
        let portrait=f("portrait.pptx")
        try OfficeWriter.slides(PDFEngine.load(f.pdf("p.pdf")),to:portrait)
        try reject("纸张比例不同的演示稿不能擅自拉伸或裁掉") { try OfficeAssembly.merge([pair[0],portrait],to:f("stretched.pptx")) }
        try expect(!FileManager.default.fileExists(atPath:f("stretched.pptx").path),"不生成半份文件")
        print("OK  editable slides, unique master ids, media isolation, custom ranges, grouping and rollback")
    }
}
