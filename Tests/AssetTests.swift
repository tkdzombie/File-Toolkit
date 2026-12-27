import AppKit
import PDFKit

enum AssetTests {
    static func exportProofs(in directory:URL) throws {
        let archive=["slim.docx","slim.xlsx","slim.pptx"].map { directory.appendingPathComponent($0) }
        let office=try Imported.officeOriginals(archive)
        let pdf=directory.appendingPathComponent("assets.pdf")
        try ImageResourceTests.make(pdf)
        var job=ExportJob(pages:office.pages + (try PDFEngine.load(pdf)),tool:.extract,options:.init(),originals:office.originals)
        let collection=try MediaCollection(job)
        var export=MediaSelection(collection)
        job.media=export
        let folder=try job.execute(to:directory) { _,_ in }
        try FileManager.default.moveItem(at:folder,to:directory.appendingPathComponent("gallery",isDirectory:true))
        export.oneCopy=true
        export.minEdge=800
        export.png=true
        job.media=export
        let filtered=try job.execute(to:directory) { _,_ in }
        try FileManager.default.moveItem(at:filtered,to:directory.appendingPathComponent("gallery-selected",isDirectory:true))
    }

    static func run() throws {
        let f=try TestFiles()
        defer { f.clean() }
        let art=try OfficeSlimTests.artwork()
        let doc=f("照片.docx"),book=f("库存.xlsx"),deck=f("展示.pptx"),pdf=f("印刷.pdf"),pic=f("彩色.png")
        try OfficeSlimTests.fixture(doc,jpg:art.jpg,png:art.png,extra:"word/media/unused.png")
        try OfficeSlimTests.workbook(book,jpg:art.jpg)
        try art.png.write(to:pic)
        try OfficeWriter.slides([Sheet(source:pic)],to:deck)
        try ImageResourceTests.make(pdf)
        let office=try Imported.officeOriginals([doc,book,deck])
        let sheets=try PDFEngine.load(pdf)
        func make(_ pages:[Sheet]) -> ExportJob {
            ExportJob(pages:pages,tool:.extract,options:.init(),originals:office.originals)
        }
        let job=make(office.pages+sheets)
        let library=try MediaCollection(job)
        let files=library.images
        try expect(files.count==6 && files.map(\.source)==[doc,doc,book,deck,pdf,pdf],"仅导出有引用的内嵌图片，来源顺序及同页去重")
        try expect(files.prefix(2).allSatisfy { $0.width==2712 && $0.height==1808 } &&
                   files.suffix(2).compactMap(\.page)==[1,2],"显示原生像素和页码")
        try expect(try Data(contentsOf:files[0].url)==art.jpg && Data(contentsOf:files[1].url)==art.png &&
                   Data(contentsOf:files[2].url)==art.jpg,"Office 原媒体按关系顺序原样保存")
        var picked=MediaSelection(library)
        try expect(picked.included.count==6,"默认全选")
        var preferred=MediaSelection(library)
        preferred.chosen.remove(0)
        preferred.oneCopy=true
        try expect(preferred.included.contains { $0.id==2 } && !preferred.visible.contains { $0.id==0 },
                   "先勾选再查重，保留后来仍勾选的同一张图")
        preferred.chosen.remove(2)
        try expect(preferred.visible.contains { $0.id==2 } && !preferred.included.contains { $0.identical==0 },
                   "查重后取消选中，当前图不替换、不跳动")
        preferred.oneCopy=false
        try expect(!preferred.chosen.contains(2) && !preferred.chosen.contains(0),"关闭去重还原每张图的选择")
        picked.oneCopy=true
        let unique=picked.visible.count
        try expect((4...5).contains(unique) && picked.included.filter({ $0.source==book }).isEmpty,"跨文件查重")
        picked.source=book
        try expect(picked.included.map(\.source)==[book],"仅显示某个来源时保留该来源自己的图片")
        picked.source=nil
        picked.oneCopy=false
        picked.minEdge=800
        try expect(picked.visible.count==4 && picked.included.count==4,"自动过滤小图")
        picked.chosen=[files[0].id,files[3].id,files[4].id]
        var export=job
        export.media=picked
        var names=[String]()
        let folder=try export.execute(to:f.root,ordered:{ names=$0 }) { _,_ in }
        try expect(try names.count==2 && Set(names)==Set(FileManager.default.contentsOfDirectory(atPath:folder.path)),
                   "仅保存筛选后勾选的结果，次序可追溯")
        try expect(try Data(contentsOf:folder.appendingPathComponent(names[0]))==art.jpg,"保留原始 JPEG")
        picked.png=true
        picked.chosen=[files[0].id]
        export.media=picked
        let opaque=try export.execute(to:f.root,ordered:{ names=$0 }) { _,_ in }
        let output=opaque.appendingPathComponent(names[0])
        let bytes=try Data(contentsOf:output)
        try expect(names.count==1 && output.pathExtension=="png" && bytes.starts(with:[137,80,78,71]) &&
                   NSBitmapImageRep(data:bytes)?.pixelsWide==2712,"转为 PNG 并保留像素")
        var changed=job.pages
        changed[0].crop.size.width=0.95
        var unsafe=make(changed)
        unsafe.media=picked
        try reject("选完后裁剪不允许原图绕过编辑") { _=try unsafe.execute(to:f.root) { _,_ in } }
        try reject("切换相近图片顺序后不能使用旧选择") {
            var stale=make(job.pages.reversed())
            stale.media=picked
            _=try stale.execute(to:f.root) { _,_ in }
        }
        var converted=sheets
        for i in converted.indices {
            converted[i].convertedFrom=(doc,try FileStamp(doc)!)
            converted[i].sourcePageCount=2
        }
        func rendered(_ pages:[Sheet]) -> ExportJob {
            .init(pages:pages,tool:.extract,options:.init(),originals:[pdf:doc])
        }
        try expect(try MediaCollection(rendered(converted)).images.map(\.source)==[doc,doc],"预览后仍读取完整 Office 原件")
        try reject("已删页的 Office 不得提取被删内容") { _=try MediaCollection(rendered([converted[1]])) }
        try reject("清空勾选不回退到全选") {
            var blank=job
            picked.chosen=[]
            blank.media=picked
            _=try blank.execute(to:f.root) { _,_ in }
        }
        try Data("tampered".utf8).write(to:files[0].url)
        try reject("预览后缓存替换不得导出") { _=try export.execute(to:f.root) { _,_ in } }
        try relationships(in:f,data:art.png)
        try orientations(in:f)
        print("OK  mixed PDF and Office pictures, lossless original bytes, dedup, filter, selection and stale previews")
    }

    static func orientations(in f:TestFiles) throws {
        let file=f("手机照片.docx")
        try OfficeWriter.package(file,main:"word/document.xml") { p in
            try p.xml("word/document.xml","<doc/>",type:"wordprocessingml.document.main")
            p.overrides += #"<Default Extension="jpg" ContentType="image/jpeg"/>"#
            let photos=(1...8).map { "media/\($0).jpg" }
            try p.links("word/_rels/document.xml.rels",photos.map { ("image",$0) })
            for (i,name) in photos.enumerated() {
                EngineTests.makeImage(try p.file("word/"+name),type:.jpeg,orientations:[i+1])
            }
        }
        let input=try Imported.officeOriginals([file])
        var job=ExportJob(pages:input.pages,tool:.extract,options:.init(),originals:input.originals)
        let library=try MediaCollection(job)
        try expect(library.images.count==8,"相同像素拍摄方向不同应保留")
        job.media=MediaSelection(library)
        job.media?.png=true
        var names=[String]()
        let target=try job.execute(to:f.root,ordered:{ names=$0 }) { _,_ in }
        let topLeft=[0,1,3,2,0,2,3,1]
        let jpeg=NSBitmapImageRep(data:try Data(contentsOf:library.images[0].url))!
        try expect(names.count==topLeft.count,"提取所有拍摄方向的照片")
        for (i,name) in names.enumerated() {
            let bytes=try Data(contentsOf:target.appendingPathComponent(name))
            let image=NSBitmapImageRep(data:bytes)!
            let color=image.colorAt(x:30,y:30)!.usingColorSpace(.sRGB)!
            // Compare against the embedded JPEG's own colour profile and
            // quantization, independent of the current display's DeviceRGB.
            let q=topLeft[i]
            let expected=jpeg.colorAt(x:30+120*(q%2),y:30+80*(q/2))!.usingColorSpace(.sRGB)!
            try expect(image.pixelsWide==(i<4 ? 240 : 160) && image.pixelsHigh==(i<4 ? 160 : 240) &&
                       abs(color.redComponent-expected.redComponent)<0.09 &&
                       abs(color.greenComponent-expected.greenComponent)<0.09 &&
                       abs(color.blueComponent-expected.blueComponent)<0.09,"拍摄方向 \(i+1) 左上角 \(color) / \(expected)")
        }
    }

    static func relationships(in f:TestFiles,data:Data) throws {
        let url=f("页眉.docx")
        try OfficeWriter.package(url,main:"word/document.xml") { p in
            try p.xml("word/document.xml","<doc/>",type:"wordprocessingml.document.main")
            try p.links("word/_rels/document.xml.rels",[("header","header.xml")])
            try Data("<header/>".utf8).write(to:p.file("word/header.xml"))
            let rels="""
            <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
              <Relationship Id="r2" Type="\(OfficeWriter.rel)/image" Target="/word/media/cover.png"/>
              <Relationship Id="r3" Type="\(OfficeWriter.rel)/image" TargetMode="External" Target="media/leak.png"/>
              <Relationship Id="r4" Type="\(OfficeWriter.rel)/image" Target="../../word/media/leak.png"/>
              <Relationship Id="r5" Type="\(OfficeWriter.rel)/hyperlink" Target="media/leak.png"/>
              <Relationship Id="r6" Type="\(OfficeWriter.rel)/header" Target="document.xml"/>
              <Relationship Id="r7" Type="\(OfficeWriter.rel)/image" Target="media/cover.png"/>
            </Relationships>
            """
            try Data(rels.utf8).write(to:p.file("word/_rels/header.xml.rels"))
            try data.write(to:p.file("word/media/cover.png"))
            try data.write(to:p.file("word/media/leak.png"))
        }
        try expect(try OfficeParts(url).connectedImages()==["word/media/cover.png"],
                   "跟随内部页眉引用，跳过外链、无关资源、越界和循环")
    }
}
