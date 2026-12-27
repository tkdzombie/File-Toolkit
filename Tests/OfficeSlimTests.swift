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
            pkg.overrides += #"<Default Extension="jpg" ContentType="image/jpeg"/>"#
            try pkg.links("word/_rels/document.xml.rels",[("image","media/portrait.jpg"),("image","media/transparent.png")])
            let body="""
            <w:document xmlns:w="\(OfficeWriter.base)/wordprocessingml/2006/main" xmlns:r="\(OfficeWriter.rel)"
              xmlns:wp="\(OfficeWriter.drawing)/wordprocessingDrawing" xmlns:a="\(OfficeWriter.drawing)/main"
              xmlns:pic="\(OfficeWriter.drawing)/picture"><w:body>
            <w:p><w:r><w:t>批量压缩 · 保留原文</w:t></w:r></w:p>
            """
            var items=""
            for i in 1...2 {
                items += """
                <w:p><w:r><w:drawing><wp:inline><wp:extent cx="4114800" cy="2743200"/>
                <wp:docPr id="\(i)" name="图 \(i)"/><a:graphic><a:graphicData uri="\(OfficeWriter.drawing)/picture">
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
