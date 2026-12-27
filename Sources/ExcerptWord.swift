import AppKit
import ImageIO
import UniformTypeIdentifiers

extension ExcerptReport {
    private struct Word {
        var content=""
        var links=[(String,String)]()
        private static var picture:String { "\(OfficeWriter.base)/drawingml/2006/picture" }
        private func escaped(_ text:String) -> String {
            let clean=text.unicodeScalars.filter { ($0.value>=32 && $0.value != 0xffff && $0.value != 0xfffe) ||
                [9,10,13].contains($0.value) }
            return String(clean).replacingOccurrences(of:"&",with:"&amp;")
                .replacingOccurrences(of:"<",with:"&lt;").replacingOccurrences(of:">",with:"&gt;")
                .replacingOccurrences(of:"\r\n",with:"\n").replacingOccurrences(of:"\r",with:"\n")
                .replacingOccurrences(of:"\n",with:"</w:t><w:br/><w:t xml:space=\"preserve\">")
                .replacingOccurrences(of:"\t",with:"</w:t><w:tab/><w:t xml:space=\"preserve\">")
        }
        mutating func paragraph(_ text:String,size:Int=22,color:String="202338",bold:Bool=false,
                                before:Int=0,after:Int=90,keep:Bool=false,accent:Bool=false) {
            let border=accent ? #"<w:pBdr><w:left w:val="single" w:sz="18" w:space="6" w:color="6769D8"/></w:pBdr>"# : ""
            content += """
            <w:p><w:pPr>\(keep ? "<w:keepNext/>" : "")\(border)
            <w:spacing w:before="\(before)" w:after="\(after)" w:line="326" w:lineRule="auto"/>
            \(accent ? #"<w:ind w:left="192"/>"# : "")</w:pPr>
            <w:r><w:rPr><w:rFonts w:ascii="Arial" w:hAnsi="Arial" w:eastAsia="PingFang SC"/>
            \(bold ? "<w:b/>" : "")<w:color w:val="\(color)"/><w:sz w:val="\(size)"/></w:rPr>
            <w:t xml:space="preserve">\(escaped(text))</w:t></w:r></w:p>
            """
        }
        mutating func image(_ img:CGImage, in pkg:inout OfficeWriter.Package) throws {
            let id=links.count+1
            guard id<=10_000 else { throw DeskError("截图过多，请分段导出。") }
            let part="media/excerpt\(id).png"
            guard let dest=CGImageDestinationCreateWithURL(try pkg.file("word/"+part) as CFURL,
                       UTType.png.identifier as CFString,1,nil) else { throw DeskError("无法写入摘录图片。") }
            CGImageDestinationAddImage(dest,img,nil)
            guard CGImageDestinationFinalize(dest) else { throw DeskError("写入摘录图片失败。") }
            links.append(("image",part))
            let scale=min(458/Double(img.width),420/Double(img.height),max(0.27,28/Double(img.height)))
            let x=max(1,Int(scale*Double(img.width)*12700)),y=max(1,Int(scale*Double(img.height)*12700))
            content += """
            <w:p><w:pPr><w:spacing w:before="0" w:after="70"/></w:pPr>
            <w:r><w:drawing><wp:inline distT="0" distB="0" distL="0" distR="0">
            <wp:extent cx="\(x)" cy="\(y)"/><wp:docPr id="\(id)" name="摘录 \(id)"/>
            <a:graphic><a:graphicData uri="\(Self.picture)">
            <pic:pic><pic:nvPicPr><pic:cNvPr id="\(id)" name="摘录 \(id)"/><pic:cNvPicPr/></pic:nvPicPr>
            <pic:blipFill><a:blip r:embed="rId\(id)"/><a:stretch><a:fillRect/></a:stretch></pic:blipFill>
            <pic:spPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="\(x)" cy="\(y)"/></a:xfrm>
            <a:prstGeom prst="rect"><a:avLst/></a:prstGeom></pic:spPr>
            </pic:pic></a:graphicData></a:graphic></wp:inline></w:drawing></w:r></w:p>
            """
        }
        func finish(_ pkg:inout OfficeWriter.Package) throws {
            if !links.isEmpty { try pkg.links("word/_rels/document.xml.rels",links) }
            try pkg.xml("word/document.xml","""
            <w:document xmlns:w="\(OfficeWriter.base)/wordprocessingml/2006/main" xmlns:r="\(OfficeWriter.rel)"
             xmlns:wp="\(OfficeWriter.base)/drawingml/2006/wordprocessingDrawing" xmlns:pic="\(Self.picture)" xmlns:a="\(OfficeWriter.drawing)">
            <w:body>\(content)<w:sectPr><w:pgSz w:w="11906" w:h="16838"/>
            <w:pgMar w:top="1100" w:bottom="1100" w:left="1220" w:right="1220" w:header="560" w:footer="560" w:gutter="0"/>
            </w:sectPr></w:body></w:document>
            """,type:"wordprocessingml.document.main")
        }
    }

    /// Export exactly the visible rectangles, never a whole original page
    /// hidden behind a Word cropping instruction.
    static func clip(_ box:CGRect,on page:Sheet,from image:CGImage) throws -> CGImage {
        let w=CGFloat(image.width)/page.crop.width, h=CGFloat(image.height)/page.crop.height
        let left=max(0,ceil((box.minX-page.crop.minX)*w))
        let top=max(0,ceil((box.minY-page.crop.minY)*h))
        let right=min(CGFloat(image.width),floor((box.maxX-page.crop.minX)*w))
        let bottom=min(CGFloat(image.height),floor((box.maxY-page.crop.minY)*h))
        guard left<right,top<bottom,let clip=image.cropping(to:CGRect(x:left,y:top,width:right-left,height:bottom-top))
        else { throw DeskError("批注范围过小，请放大范围或改用文字格式。") }
        return clip
    }

    func word(to path:URL) throws {
        try OfficeWriter.package(path,main:"word/document.xml") { pkg in
            var writer=Word()
            writer.paragraph("重点摘录",size:38,bold:true,after:70,keep:true)
            writer.paragraph("\(sections.count) 页    ·    \(count) 条",size:20,color:"62687C",keep:true)
            var index=0
            let docs=PDFEngine.Documents()
            for section in sections {
                try Task.checkCancellation()
                try autoreleasepool {
                    writer.paragraph(section.file + "    /    " + section.position,size:25,color:"4B4DCA",
                                     bold:true,before:210,after:100,keep:true)
                    var pageImage:CGImage?
                    for item in section.entries {
                        try Task.checkCancellation()
                        index+=1
                        let author=options.credit && !item.author.isEmpty ? "    ·    "+item.author : ""
                        writer.paragraph(String(format:"%02d",index)+"    "+item.title+author,size:19,
                                         color:"60677D",bold:true,before:100,after:65,keep:true)
                        if !item.quote.isEmpty { writer.paragraph(item.quote,size:23,accent:true) }
                        if item.marked && (options.pictures || item.quote.isEmpty) {
                            if pageImage==nil {
                                let view=try PDFEngine.preview(section.page,maxPixels:2600,files:docs)
                                pageImage=view.cgImage(forProposedRect:nil,context:nil,hints:nil)
                            }
                            guard let bitmap=pageImage else { throw DeskError("无法获取摘录截图。") }
                            for box in item.regions {
                                try Task.checkCancellation()
                                try writer.image(Self.clip(box,on:section.page,from:bitmap),in:&pkg)
                            }
                        }
                        if !item.comment.isEmpty { writer.paragraph(item.comment,color:"414B64",before:20) }
                    }
                }
            }
            try writer.finish(&pkg)
        }
    }
}
