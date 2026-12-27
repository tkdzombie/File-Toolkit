import AppKit
import ImageIO
import PDFKit
import UniformTypeIdentifiers

enum ScrollPagesTests {
    static func specimen(_ url:URL,height:Int=3440) throws -> Sheet {
        let w = 600
        let ctx = CGContext(data:nil,width:w,height:height,bitsPerComponent:8,bytesPerRow:0,
                            space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.setFillColor(CGColor(gray:1,alpha:1)); ctx.fill(CGRect(x:0,y:0,width:w,height:height))
        for position in stride(from:0,to:height,by:86) {
            let y = height-position-19
            ctx.setFillColor(CGColor(red:0.08,green:0.14,blue:0.25,alpha:1))
            ctx.fill(CGRect(x:42,y:y,width:263,height:19))
            ctx.fill(CGRect(x:389,y:y,width:161,height:19))
            ctx.setFillColor(CGColor(red:0.3,green:0.4,blue:0.8,alpha:1))
            ctx.fill(CGRect(x:42,y:y-32,width:410,height:11))
        }
        // A one-pixel edge marker makes a missing or repeated row observable.
        for y in 0..<height {
            ctx.setFillColor(CGColor(red:CGFloat(y%251)/255,green:CGFloat(y/251)/255,blue:0.1,alpha:1))
            ctx.fill(CGRect(x:0,y:y,width:1,height:1))
        }
        let dst = CGImageDestinationCreateWithURL(url as CFURL,UTType.png.identifier as CFString,1,nil)!
        CGImageDestinationAddImage(dst,ctx.makeImage()!,nil)
        guard CGImageDestinationFinalize(dst) else { throw DeskError("长图样本") }
        return try PDFEngine.load(url)[0]
    }
    static func run() throws {
        let white = 0
        var bands = Array(repeating:white,count:3200)
        for y in 800..<1060 { bands[y] = 170 }
        for y in 2080..<2200 { bands[y] = 200 }
        let ranges = try ScrollPages.partitions(bands,capacity:1100)
        try expect(ranges.count == 3 && ranges[0].upperBound > 1060 &&
                   !(2080...2200).contains(ranges[1].upperBound),"切线应避开字行 \(ranges)")
        let more = try ScrollPages.partitions(Array(repeating:28,count:12_553),capacity:1430)
        try expect(more.count == 9 && more.flatMap(Array.init)==Array(0..<12_553),"没有空白也要保留所有行一次")
        try expect(try ScrollPages.partitions([0],capacity:1) == [0..<1],"单行")
        try expect(try ScrollPages.partitions(Array(repeating:0,count:1003),capacity:1000).count == 1,
                   "只多几个像素不要生成尾页")
        try reject("无列宽") { _ = try ScrollPages.partitions([1,2,3],capacity:0) }
        try reject("超多极窄页应给出明确提示") { _ = try ScrollPages.partitions(Array(repeating:0,count:32000),capacity:2) }
        var seed = UInt64(1587)
        for _ in 0..<220 {
            seed = seed &* 6364136223846793005 &+ 1
            let length = 1+Int(seed%10000), span = 32+Int((seed>>20)%2400)
            let weights = (0..<length).map { ($0+length)%23 > 7 ? $0 % 127 : 0 }
            let slices = try ScrollPages.partitions(weights,capacity:span)
            try expect(slices.allSatisfy { !$0.isEmpty && Double($0.count)<=Double(span)*1.11+1 } &&
                       slices.first?.lowerBound==0 && slices.last?.upperBound==length &&
                       zip(slices,slices.dropFirst()).allSatisfy { $0.upperBound == $1.lowerBound },
                       "切分不漏行，无越界 \(length), \(span)")
        }
        print("OK  blank-line breaks and continuous coverage of 220 varied strip lengths")
        let f = try TestFiles()
        defer { f.clean() }
        let source = try specimen(f("长截图.png"))
        for turns in 0..<4 {
            var picture = source
            picture.turns = turns
            let out = f("分页\(turns).pdf")
            let ranges = try ScrollPages.write(picture,paper:.a4,margin:18,to:out)
            guard let doc = PDFDocument(url:out) else { throw DeskError("分页结果无效") }
            try expect(doc.pageCount==4 && ranges.count==4 && ranges.last?.upperBound==3440,"A4 分页数 \(ranges)")
            for i in 0..<doc.pageCount {
                let dim = PDFEngine.visibleSize(doc.page(at:i)!)
                try expect(abs(min(dim.width,dim.height)-LayoutPaper.a4.size.width)<0.1 &&
                           (dim.width > dim.height) == (turns%2==1),"按长图方向选择纸张")
                if i < 3 {
                    let reversed = turns == 1 || turns == 2
                    let offset = reversed ? 3440-ranges[i].upperBound : ranges[i].upperBound
                    try expect((20...39).contains(offset%86) || (52...85).contains(offset%86),
                               "不在字行中间切开 \(turns) \(offset)")
                }
            }
        }
        var long = try specimen(f("两万像素.png"),height:20_000)
        long.crop = CGRect(x:0.1,y:0.05,width:0.8,height:0.9)
        let ranges2 = try ScrollPages.write(long,paper:.letter,margin:24,to:f("scroll.pdf"))
        try expect(ranges2.last?.upperBound==18_000 && ranges2.count > 25,"分页不应先把整张长图缩小到 12000")
        try reject("无效边距") { _ = try ScrollPages.write(long,paper:.letter,margin:.infinity,to:f("bad.pdf")) }
        print("OK  portrait, landscape, four rotations, 20k pixels with native crop and actual paper size")
        let raw = f("保留图片像素.pdf")
        try PDFEngine.export([long.fullPage],to:raw,paper:.original,margin:18,join:.separate,gap:0)
        let native = CGPDFDocument(raw as CFURL)!
        let first = native.page(at:1)!
        let parts = try PDFResourceReader().images(on:first)
        var height = 0
        guard let stream = parts.first, let dict = CGPDFStreamGetDictionary(stream),
              CGPDFDictionaryGetInteger(dict,"Height",&height) else { throw DeskError("无法检查嵌入图片") }
        try expect(height==20_000,"超长原图 PDF 不能误用预览上限 \(height)")
        let bounds = first.getBoxRect(.mediaBox)
        try expect(bounds.height <= 14_400 && abs((bounds.width-36)/(bounds.height-36)-0.03)<0.00001,"限制纸张尺寸时保持原图比例")
        withExtendedLifetime(native) {}
        print("OK  native 20k image resource with a portable media box and proportional margins")
    }

    @MainActor static func workflow() async throws {
        let f = try TestFiles()
        defer { f.clean() }
        let name = "FileToolkit.test.scroll." + UUID().uuidString
        let defaults = UserDefaults(suiteName:name)!
        defer { defaults.removePersistentDomain(forName:name) }
        let original = try specimen(f("页面.png"))
        let originalData = try Data(contentsOf:original.source)
        let paper = try f.pdf("开头.pdf")
        let d = Desk(presetStore:defaults)
        defer { d.cleanup() }
        d.load([paper,original.source,original.source],as:.organize)
        try await BatchTests.wait(d)
        let base = d.pages
        d.options.range = "2,1"
        d.paginatePhotos()
        try await BatchTests.wait(d)
        try expect(d.error == nil && d.pages.count == 6 && d.pages.first?.id == base[0].id &&
                   d.pages.last?.id == base[2].id,"仅处理范围内的长图 \(d.error ?? "")")
        try expect(try d.job().pages.map(\.id) == [1,2,3,4,0].map { d.pages[$0].id },"重排后范围要与选择一致")
        try expect(d.pages[2].fileGroup==original.source && d.original(d.pages[2])==original.source,"源名称正确")
        d.undo()
        try expect(d.pages.map(\.id) == base.map(\.id) && d.options.range=="2,1","一次撤销回到长图")
        d.redo()
        try expect(d.pages.count==6,"重新分页")
        d.reset()
        d.load([original.source],as:.photo)
        try await BatchTests.wait(d)
        d.options.paper = .a4
        d.options.margin = 18
        d.paginatePhotos()
        try await BatchTests.wait(d)
        try expect(d.tool == .photo && d.pages.count==4 && d.pages.allSatisfy { !$0.isPicture },"四页可独立调整")
        d.savePreset()
        let next = Desk(presetStore:defaults)
        defer { next.cleanup() }
        next.receive([original.source])
        try await BatchTests.wait(next)
        guard let output = next.result, let document = PDFDocument(url:output) else { throw DeskError(next.error ?? "没有分页结果") }
        try expect(next.quickResult && document.pageCount == 4 && output.deletingLastPathComponent().path==f.root.path,
                   "下次拖入自动分页并写在原图旁 \(output.lastPathComponent)")
        try expect(try Data(contentsOf:original.source) == originalData,"保留长图")
        next.reset()
        let small = try specimen(f("正方形.png"),height:600)
        next.receive([small.source])
        try await BatchTests.wait(next)
        try expect(next.pages.count == 1 && next.pages[0].source==small.source && next.result != nil,"短图保持单页")
        next.reset()
        let screen = try specimen(f("宽屏截图.png"),height:1067)
        next.receive([screen.source])
        try await BatchTests.wait(next)
        try expect(next.pages.count == 1 && next.pages.first?.isPicture == true && next.result != nil,
                   "自动分页预设应跳过 16:9 的常规截图")
        next.quickResult = false
        next.paginatePhotos()
        try await BatchTests.wait(next)
        try expect(next.pages.count == 2,"手动时仍可分页")
        let phone = try specimen(f("手机截图.png"),height:1300)
        let tall = try specimen(f("长票据.png"),height:1440)
        next.reset()
        next.receive([phone.source,tall.source])
        try await BatchTests.wait(next)
        try expect(next.pages.count == 3 && next.pages.first?.source == phone.source &&
                   next.pages.last?.isPaginatedPhoto == true,"普通手机截屏保持一页，仅自动切分比例至少 2.4 的长图")
        next.clearPreset(.photo)
        next.reset()
        next.receive([original.source])
        try await BatchTests.wait(next)
        try expect(next.pages.count==1 && next.pages.first?.isPicture==true,"清除预设后默认原图")
        print("OK  selective page expansion, mixed documents, grouped undo, saved drop behaviour and ordinary photos")
    }
}
