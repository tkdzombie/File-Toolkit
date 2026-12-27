import AppKit
import ImageIO

enum OfficeSlimTests {
    static func artwork() throws -> (jpg:Data,png:Data) {
        let w=2712,h=1808
        guard let ctx=CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:0,
                                space:CGColorSpace(name:CGColorSpace.sRGB)!,
                                bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else { throw DeskError("无法构造大图") }
        ctx.clear(.init(x:0,y:0,width:w,height:h))
        for i in 0..<32_000 {
            let color=CGColor(red:CGFloat(i*17%119)/119,green:CGFloat(i*59%139)/139,blue:CGFloat(i*31%61)/61,alpha:1)
            ctx.setFillColor(color)
            ctx.fillEllipse(in:.init(x:122+i*739%2400,y:96+i*997%1550,width:22,height:30))
        }
        ctx.setFillColor(CGColor(red:0.9,green:0.1,blue:0.12,alpha:1))
        ctx.fill(CGRect(x:1120,y:730,width:492,height:348))
        let img=ctx.makeImage()!
        return (try PhotoEngine.data(img,codec:.jpg,dpi:144,quality:0.96),
                try PhotoEngine.data(img,codec:.png,dpi:144,quality:1))
    }
    static func fixture(_ file:URL,jpg:Data,png:Data,extra:String?=nil) throws {
        try OfficeWriter.package(file,main:"word/document.xml") { pkg in
            let drawing=OfficeWriter.base+"/drawingml/2006"
            pkg.overrides += #"<Default Extension="jpg" ContentType="image/jpeg"/>"#
            try pkg.links("word/_rels/document.xml.rels",[("image","media/portrait.jpg"),("image","media/transparent.png")])
            let body="""
            <w:document xmlns:w="\(OfficeWriter.base)/wordprocessingml/2006/main" xmlns:r="\(OfficeWriter.rel)"
              xmlns:wp="\(drawing)/wordprocessingDrawing" xmlns:a="\(OfficeWriter.drawing)"
              xmlns:pic="\(drawing)/picture"><w:body>
            <w:p><w:r><w:t>批量压缩 · 保留原文</w:t></w:r></w:p>
            """
            var items=""
            for i in 1...2 {
                items += """
                <w:p><w:r><w:drawing><wp:inline><wp:extent cx="4114800" cy="2743200"/>
                <wp:docPr id="\(i)" name="图 \(i)"/><a:graphic><a:graphicData uri="\(drawing)/picture">
                <pic:pic><pic:nvPicPr><pic:cNvPr id="\(i)" name="图 \(i)"/><pic:cNvPicPr/></pic:nvPicPr>
                <pic:blipFill><a:blip r:embed="rId\(i)"/><a:stretch><a:fillRect/></a:stretch></pic:blipFill>
                <pic:spPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="4114800" cy="2743200"/></a:xfrm>
                <a:prstGeom prst="rect"><a:avLst/></a:prstGeom></pic:spPr></pic:pic>
                </a:graphicData></a:graphic></wp:inline></w:drawing></w:r></w:p>
                """
            }
            try pkg.xml("word/document.xml",body+items+"</w:body></w:document>",type:"wordprocessingml.document.main")
            try jpg.write(to:pkg.file("word/media/portrait.jpg"))
            try png.write(to:pkg.file("word/media/transparent.png"))
            try Data("preview".utf8).write(to:pkg.file("docProps/thumbnail.jpg"))
            if let extra { try Data("sample".utf8).write(to:pkg.file(extra)) }
        }
    }
    static func run() throws {
        let f=try TestFiles()
        defer { f.clean() }
        let media=try artwork()
        let doc=f("带照片.docx"),out=f("带照片-瘦身.docx")
        try fixture(doc,jpg:media.jpg,png:media.png)
        let original=try Data(contentsOf:doc)
        let result=try OfficeSlim.write(doc,to:out,options:.init())
        try expect(result.changed==2 && result.after<result.before && result.before==original.count,
                   "应减小两张大图的体积 \(result.changed) / \(result.before) / \(result.after)")
        let old=try OPCArchive(doc),new=try OPCArchive(out)
        try expect(new.names==old.names && (try Data(contentsOf:doc))==original,"目录不变且原件受保护")
        for name in old.names {
            let value=try new.read(name)
            if name.hasPrefix("word/media/") {
                let source=CGImageSourceCreateWithData(value as CFData,nil)!
                let img=CGImageSourceCreateImageAtIndex(source,0,nil)!
                try expect(img.width==1800 && img.height==1200,"压缩后像素尺寸 \(name) \(img.width)x\(img.height)")
                let rep=NSBitmapImageRep(cgImage:img)
                let center=rep.colorAt(x:900,y:600)!.usingColorSpace(.sRGB)!
                let previous=NSBitmapImageRep(data:try old.read(name))!.colorAt(x:1356,y:904)!.usingColorSpace(.sRGB)!
                try expect(previous.redComponent>0.82 && previous.greenComponent<0.4 &&
                           abs(previous.redComponent-center.redComponent)<0.035 &&
                           abs(previous.greenComponent-center.greenComponent)<0.035 &&
                           abs(previous.blueComponent-center.blueComponent)<0.035,
                           "红色区域保真 \(name) \(previous) → \(center)")
                if name.hasSuffix(".png") { try expect(rep.colorAt(x:2,y:2)!.alphaComponent<0.001,"透明边保留") }
            } else { try expect(try value==old.read(name),"非媒体成员不变 \(name)") }
        }
        let plain=f("纯文字.xlsx")
        let limited=f("预算.docx")
        let budget=max(1,Int(result.after/1000)-10)
        let smaller=try OfficeSlim.write(doc,to:limited,options:.init(limitKB:budget))
        try expect(smaller.after<=budget*1000 && smaller.after<result.after,"按实际 ZIP 大小限制体积")
        let roomy=f("足够大.docx")
        let originalSize=try OfficeSlim.write(doc,to:roomy,options:.init(limitKB:1_000_000))
        try expect(try originalSize.changed==0 && Data(contentsOf:roomy)==original,"已满足用户上限时不重编码图片")
        print("OK  Office compression \(result.before) → \(result.after) bytes, \(budget) KB limit → \(smaller.after) bytes")
        try OfficeWriter.workbook([[["0001","原样保留"]]],to:plain)
        let same=f("不增加.xlsx")
        let untouched=try OfficeSlim.write(plain,to:same,options:.init())
        try expect(try untouched.changed==0 && Data(contentsOf:plain)==Data(contentsOf:same),"无图时逐字节相同")
        let impossible=f("上限过低.docx")
        try reject("单个文件不可悄悄超限") { _=try OfficeSlim.write(doc,to:impossible,options:.init(limitKB:1)) }
        try expect(!FileManager.default.fileExists(atPath:impossible.path),"压缩失败不留下半成品")
        for extra in ["_xmlsignatures/sig1.xml","word/vbaProject.bin"] {
            let input=f("特殊.docx")
            try fixture(input,jpg:Data(),png:Data(),extra:extra)
            try reject("不能改写签名或宏文档") { _=try OfficeSlim.write(input,to:impossible,options:.init()) }
            try FileManager.default.removeItem(at:input)
        }
        print("OK  JPEG and transparent PNG in Word, all non-media parts byte-identical, no-op, limits and protected packages")
    }
}

extension OfficeSlimTests {
    static func workbook(_ file:URL,jpg:Data) throws {
        let s=OfficeWriter.base+"/spreadsheetml/2006/main"
        let r=OfficeWriter.rel
        let a=OfficeWriter.base+"/drawingml/2006"
        try OfficeWriter.package(file,main:"xl/workbook.xml") { pkg in
            pkg.overrides += #"<Default Extension="jpg" ContentType="image/jpeg"/>"#
            try pkg.xml("xl/workbook.xml","""
            <workbook xmlns="\(s)" xmlns:r="\(r)"><sheets>
              <sheet name="库存" sheetId="1" r:id="rId1"/>
            </sheets></workbook>
            """,type:"spreadsheetml.sheet.main")
            try pkg.links("xl/_rels/workbook.xml.rels",[("worksheet","worksheets/sheet1.xml")])
            try pkg.xml("xl/worksheets/sheet1.xml","""
            <worksheet xmlns="\(s)" xmlns:r="\(r)">
              <sheetData>
                <row r="1"><c r="A1" t="inlineStr"><is><t>入库量</t></is></c><c r="B1" t="inlineStr"><is><t>000523</t></is></c></row>
                <row r="2"><c r="A2"><v>30</v></c></row><row r="3"><c r="A3"><v>22</v></c></row>
                <row r="4"><c r="A4"><f>SUM(A2:A3)</f><v>52</v></c></row>
              </sheetData>
              <drawing r:id="rId1"/>
            </worksheet>
            """,type:"spreadsheetml.worksheet")
            try pkg.links("xl/worksheets/_rels/sheet1.xml.rels",[("drawing","../drawings/drawing1.xml")])
            try pkg.xml("xl/drawings/drawing1.xml","""
            <xdr:wsDr xmlns:xdr="\(a)/spreadsheetDrawing" xmlns:a="\(a)/main" xmlns:r="\(r)">
                <xdr:oneCellAnchor><xdr:from><xdr:col>0</xdr:col><xdr:colOff>0</xdr:colOff><xdr:row>5</xdr:row><xdr:rowOff>0</xdr:rowOff></xdr:from>
                <xdr:ext cx="3429000" cy="2286000"/>
                <xdr:pic><xdr:nvPicPr><xdr:cNvPr id="1" name="库存照片"/><xdr:cNvPicPr/></xdr:nvPicPr>
                <xdr:blipFill><a:blip r:embed="rId1"/><a:stretch><a:fillRect/></a:stretch></xdr:blipFill>
                <xdr:spPr><a:prstGeom prst="rect"><a:avLst/></a:prstGeom></xdr:spPr></xdr:pic><xdr:clientData/>
                </xdr:oneCellAnchor>
            </xdr:wsDr>
            """,type:"drawing")
            try pkg.links("xl/drawings/_rels/drawing1.xml.rels",[("image","../media/image1.jpg")])
            try jpg.write(to:pkg.file("xl/media/image1.jpg"))
        }
    }

    static func exportProofs(in folder:URL) throws {
        let files=try TestFiles()
        defer { files.clean() }
        let art=try artwork()
        let png=files("shape.png")
        try art.png.write(to:png)
        func file(_ name:String) -> URL { folder.appendingPathComponent(name) }
        try fixture(file("slim.docx"),jpg:art.jpg,png:art.png)
        try workbook(file("slim.xlsx"),jpg:art.jpg)
        try OfficeWriter.slides([Sheet(source:png)],to:file("slim.pptx"))
        var printJobs=[WordConverter.Conversion]()
        for ext in ["docx","xlsx","pptx"] {
            let doc=file("slim."+ext),out=file("small."+ext)
            let summary=try OfficeSlim.write(doc,to:out,options:.init())
            try expect(summary.changed>0 && summary.after<summary.before,"\(ext) 未压缩 \(summary.before) / \(summary.after)")
            printJobs.append(.init(source:doc,target:file("slim-"+ext+".pdf")))
            printJobs.append(.init(source:out,target:file("small-"+ext+".pdf")))
        }
        try WordConverter.convert(printJobs)
    }
}
