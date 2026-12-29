import AppKit
import PDFKit

enum SVGTests {
    static func run() throws {
        let f = try TestFiles()
        defer { f.clean() }
        let file = f("透明 图标.SVG")
        let body = """
        <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 60 30">
          <defs><rect width="20" height="10" id="bar" fill="#e00"/></defs>
          <use href="#bar" x="5" y="3"/>
          <path d="M40 20h10v5H40z" fill="blue"/>
        </svg>
        """
        try body.write(to:file,atomically:true,encoding:.utf8)
        try expect(Tool.detect([file]) == .raster && Tool.detect([file,file]) == .raster &&
                   Tool.detect([file,f("照片.jpg")]) == .photo && Tool.resolved(.word,files:[file]) == .photo &&
                   Tool.search("SVG 转 JPG").first == .raster && Tool.search("SVG 转 PDF").first == .photo,
                   "SVG 文件识别、混合图片、搜索和转 PDF 入口")
        let imported = try Imported.read([file],in:f("源"),update:{ _ in })
        guard let page = imported.pages.first else { throw DeskError("SVG 未导入") }
        try expect(page.isPicture && page.isSVG && !page.isPDF,"SVG 应作为矢量图片导入")
        try expect(try PDFEngine.dimensions(page) == CGSize(width:60,height:30),"viewBox 尺寸")
        let view = try PDFEngine.preview(page,maxPixels:120)
        try expect(view.size == CGSize(width:120,height:60),"SVG 预览比例")
        var options = ExportOptions()
        options.pixels = 600
        for format in PictureFormat.allCases {
            options.format = format
            let job = ExportJob(pages:[page],tool:.raster,options:options,originals:imported.originals)
            let result = try job.execute(to:f("导出." + job.suffix)) { _,_ in }
            guard let bitmap = NSBitmapImageRep(data:try Data(contentsOf:result)),
                  let edge = bitmap.colorAt(x:10,y:10)?.usingColorSpace(.sRGB),
                  let red = bitmap.colorAt(x:110,y:60)?.usingColorSpace(.sRGB),
                  let blue = bitmap.colorAt(x:450,y:225)?.usingColorSpace(.sRGB)
            else { throw DeskError("无法读取 SVG 转换后的图像") }
            try expect(bitmap.pixelsWide == 600 && bitmap.pixelsHigh == 300,"SVG 输出尺寸和宽高比")
            try expect(format == .png ? edge.alphaComponent == 0 :
                        min(edge.redComponent,edge.greenComponent,edge.blueComponent) > 0.96,
                       "PNG 保留透明，JPG 使用白色背景")
            try expect(red.redComponent > 0.8 && red.blueComponent < 0.1 &&
                       blue.blueComponent > 0.9 && blue.redComponent < 0.1, "SVG 内部引用、路径颜色及方向")
        }
        var rotated = page
        rotated.rotateClockwise()
        let pdf = f("图标.pdf")
        try PDFEngine.export([page,rotated],to:pdf,paper:.original,margin:0,join:.separate,gap:0)
        guard let filePDF = PDFDocument(url:pdf), filePDF.pageCount == 2,
              let second = filePDF.page(at:1) else { throw DeskError("SVG 批量转 PDF") }
        try expect(second.bounds(for:.mediaBox).size == CGSize(width:30,height:60),"SVG 旋转方向")
        try expect(try String(contentsOf:file,encoding:.utf8) == body,"不改动 SVG 原件")
        let embedded = f("带图.svg")
        let sample = """
        <svg xmlns="http://www.w3.org/2000/svg" width="80" viewBox="0 0 40 20">
          <image href="data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAoAAAAKCAIAAAACUFjqAAAAE0lEQVR4nGP8z4APMOGVZRip0gBBLAETee26JgAAAABJRU5ErkJggg==" width="10" height="10"/>
        </svg>
        """
        try sample.write(to:embedded,atomically:true,encoding:.utf8)
        let inline = try PDFEngine.load(embedded)[0]
        try expect(try PDFEngine.dimensions(inline) == CGSize(width:80,height:40), "SVG 单边尺寸")
        let bitmap = try PDFEngine.raster(inline,size:CGSize(width:80,height:40),fill:false,alpha:true)
        let pixel = NSBitmapImageRep(cgImage:bitmap).colorAt(x:10,y:10)
        try expect((pixel?.redComponent ?? 0)>0.9 && (pixel?.greenComponent ?? 1)<0.1, "SVG 内嵌 PNG")
        let broken = f("不支持.svg")
        let invalid = [
            "<svg xmlns='http://www.w3.org/2000/svg' width='20' height='20'><rect>",
            "<!DOCTYPE svg><svg/>",
            "<svg><script>alert(1)</script></svg>",
            "<svg><image href='file:///example.png'/></svg>",
            "<svg><use href='https://example.invalid/#x'/></svg>",
            "<svg><style>rect{fill:url(https://example.invalid/p)}</style></svg>",
            "<svg><g id='cycle'><use href='#cycle'/></g></svg>",
            "<svg width='123456789' height='10'><rect width='4' height='4'/></svg>"
        ]
        for sample in invalid {
            try sample.write(to:broken,atomically:true,encoding:.utf8)
            try reject("须拒绝异常或非独立 SVG (sample)") { _ = try PDFEngine.load(broken) }
        }
        print("OK  static SVG, direct JPG, transparent PNG, PDF rotation and blocked external resources")
    }
}
