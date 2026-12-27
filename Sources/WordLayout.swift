import AppKit
import CoreText
import ImageIO
import UniformTypeIdentifiers

enum WordLayout:String, CaseIterable, Codable {
    case flow = "正文表格", boxes = "文本框", image = "原页图"
}

extension OfficeWriter {
    private static let wps = "http://schemas.microsoft.com/office/word/2010/wordprocessingShape"
    private static let pic = "\(base)/drawingml/2006/picture"
    private static func anchor(_ id:Int, box:CGRect, behind:Bool, content:String) -> String {
        let width = max(1,Int(box.width)),height = max(1,Int(box.height))
        return """
        <w:r><w:drawing><wp:anchor distT="0" distB="0" distL="0" distR="0" simplePos="0"
        relativeHeight="\(behind ? 0 : id)" behindDoc="\(behind ? 1 : 0)" locked="0" layoutInCell="1" allowOverlap="1">
        <wp:simplePos x="0" y="0"/>
        <wp:positionH relativeFrom="page"><wp:posOffset>\(Int(box.minX))</wp:posOffset></wp:positionH>
        <wp:positionV relativeFrom="page"><wp:posOffset>\(Int(box.minY))</wp:posOffset></wp:positionV>
        <wp:extent cx="\(width)" cy="\(height)"/><wp:wrapNone/>
        <wp:docPr id="\(id)" name="\(behind ? "背景" : "文本") \(id)"/>
        <wp:cNvGraphicFramePr/><a:graphic><a:graphicData uri="\(behind ? pic : wps)">
        \(content)</a:graphicData></a:graphic></wp:anchor></w:drawing></w:r>
        """
    }
    private static func background(_ id:Int, index:Int, size:CGSize) -> String {
        let contents = """
        <pic:pic><pic:nvPicPr><pic:cNvPr id="\(id)" name="image\(index).png"/><pic:cNvPicPr/></pic:nvPicPr>
        <pic:blipFill><a:blip r:embed="rId\(index)"/><a:stretch><a:fillRect/></a:stretch></pic:blipFill>
        <pic:spPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="\(Int(size.width))" cy="\(Int(size.height))"/></a:xfrm>
        <a:prstGeom prst="rect"><a:avLst/></a:prstGeom><a:noFill/><a:ln><a:noFill/></a:ln></pic:spPr></pic:pic>
        """
        return anchor(id,box:.init(origin:.zero,size:size),behind:true,content:contents)
    }

    private static func wordBox(_ id:Int, _ entry:SlideText.Entry, size:CGSize) -> String {
        let box = entry.box
        let rect = box.rect.applying(.init(scaleX:size.width,y:size.height))
        let along = rect.width
        let cross = rect.height
        let font = CTFontCreateWithName("PingFangSC-Regular" as CFString,100,nil)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string:box.text,attributes:[.font:font]))
        let measure = max(1,CGFloat(CTLineGetTypographicBounds(line,nil,nil,nil)))
        let pt = min(400,max(1,min(cross * 0.82,along * 98 / measure)/12700))
        // Word sizes are half points. Drawing positions are EMUs.
        let halfPoints = Int((pt * 2).rounded())
        let bounds = CGRect(x:rect.midX - along * 0.56,y:rect.midY - cross * 0.7,width:along * 1.12,height:cross * 1.4)
        let raw = box.text.unicodeScalars.filter { $0.value >= 32 && $0.value != 0xfffe && $0.value != 0xffff }
        let value = String(raw).replacingOccurrences(of:"&",with:"&amp;")
            .replacingOccurrences(of:"<",with:"&lt;").replacingOccurrences(of:">",with:"&gt;")
        let color = String(format:"%06X",entry.color)
        let body = """
        <wps:wsp><wps:cNvSpPr txBox="1"/><wps:spPr>
        <a:xfrm><a:off x="0" y="0"/><a:ext cx="\(max(1,Int(bounds.width)))" cy="\(max(1,Int(bounds.height)))"/></a:xfrm>
        <a:prstGeom prst="rect"><a:avLst/></a:prstGeom><a:noFill/><a:ln><a:noFill/></a:ln></wps:spPr>
        <wps:txbx><w:txbxContent><w:p><w:pPr><w:snapToGrid w:val="0"/>
        <w:spacing w:before="0" w:after="0" w:line="\(Int(pt*24))" w:lineRule="exact"/><w:jc w:val="center"/></w:pPr>
        <w:r><w:rPr><w:rFonts w:ascii="Arial" w:hAnsi="Arial" w:eastAsia="PingFang SC"/>
        <w:color w:val="\(color)"/><w:sz w:val="\(halfPoints)"/><w:szCs w:val="\(halfPoints)"/></w:rPr>
        <w:t xml:space="preserve">\(value)</w:t></w:r></w:p></w:txbxContent></wps:txbx>
        <wps:bodyPr wrap="none" lIns="0" tIns="0" rIns="0" bIns="0" anchor="ctr"><a:noAutofit/></wps:bodyPr></wps:wsp>
        """
        return anchor(id,box:bounds,behind:false,content:body)
    }

    static func wordLayout(_ pages:[Sheet],to target:URL,editable:Bool,forceOCR:Bool) throws {
        try package(target,main:"word/document.xml") { pkg in
            var links = [(String,String)]()
            var body = ""
            var id = 0,fields = 0,rotated = false
            let documents = PDFEngine.Documents()
            for (i,page) in pages.enumerated() {
                try Task.checkCancellation()
                try autoreleasepool {
                    let n = i + 1
                    let path = "media/image\(n).png"
                    let preview = try PDFEngine.preview(page,maxPixels:2600,files:documents)
                    guard let image = preview.cgImage(forProposedRect:nil,context:nil,hints:nil),
                          let dest = CGImageDestinationCreateWithURL(try pkg.file("word/"+path) as CFURL,
                                                                     UTType.png.identifier as CFString,1,nil)
                    else { throw DeskError("无法还原第 \(n) 页。") }
                    // Some Word readers ignore the angle of a text frame or
                    // reflow CJK clusters vertically. Never erase these glyphs.
                    let keepPage = !page.turns.isMultiple(of:4)
                    rotated = rotated || keepPage
                    let boxes = editable && !keepPage ? try TextEngine.boxes(page,forceOCR:forceOCR,files:documents) : []
                    let slide = try SlideText(image,boxes:boxes)
                    CGImageDestinationAddImage(dest,slide.background,nil)
                    guard CGImageDestinationFinalize(dest) else { throw DeskError("无法生成第 \(n) 页的背景。") }
                    links.append(("image",path))
                    let original = try PDFEngine.dimensions(page)
                    let edge = max(original.width,original.height)
                    let scale = page.isPicture ? 842/edge : min(1,1584/edge)
                    let width = max(1440,Int((original.width*scale*20).rounded()))
                    let height = max(1440,Int((original.height*scale*20).rounded()))
                    let available = CGSize(width:width*635,height:height*635)
                    let factor = min(available.width/original.width,available.height/original.height)
                    let size = CGSize(width:original.width*factor,height:original.height*factor)
                    let section = """
                    <w:sectPr><w:type w:val="nextPage"/>
                    <w:pgSz w:w="\(width)" w:h="\(height)" w:orient="\(width>height ? "landscape":"portrait")"/>
                    <w:pgMar w:top="0" w:bottom="0" w:left="0" w:right="0" w:header="0" w:footer="0" w:gutter="0"/></w:sectPr>
                    """
                    body += """
                    <w:p><w:pPr><w:spacing w:before="0" w:after="0" w:line="20" w:lineRule="exact"/>
                    \(n < pages.count ? section : "")</w:pPr>
                    """
                    id += 1
                    body += background(id,index:n,size:size)
                    for entry in slide.entries {
                        try Task.checkCancellation()
                        id += 1
                        fields += 1
                        body += wordBox(id,entry,size:size)
                    }
                    body += "</w:p>"
                    if n == pages.count { body += section }
                }
            }
            if editable && fields == 0 && !rotated { throw DeskError("未识别到文字，可选择“原页图”。") }
            try pkg.links("word/_rels/document.xml.rels",links)
            try pkg.xml("word/document.xml","""
            <w:document xmlns:w="\(base)/wordprocessingml/2006/main" xmlns:r="\(rel)"
            xmlns:wp="\(base)/drawingml/2006/wordprocessingDrawing" xmlns:pic="\(pic)" xmlns:a="\(drawing)"
            xmlns:wps="\(wps)"><w:body>\(body)</w:body></w:document>
            """,type:"wordprocessingml.document.main")
        }
    }
}
