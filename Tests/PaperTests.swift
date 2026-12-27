import AppKit
import PDFKit

enum PaperTests {
    @MainActor static func run() async throws {
        let f = try TestFiles()
        defer { f.clean() }
        let a = try f.pdf("portrait.pdf",size:CGSize(width:300,height:600))
        let b = try f.pdf("landscape.pdf",size:CGSize(width:600,height:300))
        let inputs = try PDFEngine.load(a)+PDFEngine.load(b)
        let d = Desk()
        defer { d.cleanup() }
        d.load([a,b],as:.organize)
        try await BatchTests.wait(d)
        d.options.grouping = .perSource
        d.options.range = "2,1"
        d.sizePages()
        try expect(d.tool == .layout && d.options.layout.pattern == .fit && d.options.layout.margin == 0 &&
                   d.options.grouping == .perSource && d.options.range == "2,1","快速入口保留分组与选择，不添加边距")
        for action in [Tool.edit,.mark,.protect] {
            d.changeTool(.word)
            d.options.grouping = action == .edit ? .perSource:.together
            let prior = d.options.grouping
            d.quickAction(action)
            try expect(d.options.grouping == prior && d.tool == action && d.options.range == "2,1","预览快捷操作保留已选分组")
        }
        d.sizePages()
        var opts = d.options.layout
        opts.paper = .a5
        func check(_ tag:String,_ sizes:[CGSize]) throws {
            let output = f(tag+".pdf")
            try opts.write(inputs,to:output)
            guard let file = PDFDocument(url:output), file.pageCount == sizes.count else { throw DeskError("排版页数异常") }
            for i in sizes.indices {
                let actual = file.page(at:i)!.bounds(for:.mediaBox).size
                let mm = CGSize(width:actual.width*25.4/72,height:actual.height*25.4/72)
                try expect(abs(mm.width-sizes[i].width) < 0.01 && abs(mm.height-sizes[i].height)<0.01,"\(tag) 纸张毫米 \(mm)")
                try expect(file.page(at:i)?.string?.contains(i==0 ? "portrait.pdf":"landscape.pdf") == true,"纸张更改不丢原生文字")
            }
        }
        try check("A5",[.init(width:148,height:210),.init(width:210,height:148)])
        opts.orientation = .portrait
        opts.paper = .b5
        try check("B5",Array(repeating:.init(width:176,height:250),count:2))
        opts.orientation = .landscape
        opts.paper = .legal
        try check("Legal",Array(repeating:.init(width:355.6,height:215.9),count:2))
        opts.customMM = CGSize(width:126.8,height:73.4)
        try check("贴纸",Array(repeating:.init(width:126.8,height:73.4),count:2))
        opts.customMM = CGSize(width:90,height:135)
        opts.margin = 6
        try check("小票",Array(repeating:.init(width:90,height:135),count:2))
        try opts.write(inputs,to:f("proof.pdf"),only:1)
        let proof = try PDFEngine.load(f("proof.pdf"))
        try expect(proof.count == 1 && abs((try PDFEngine.dimensions(proof[0]).width)*25.4/72-90)<0.01,
                   "指定输出纸张预览一致")
        d.options.layout = opts
        guard let preset = DragPreset.capture(.layout,d.options) else { throw DeskError("合法纸张预设失败") }
        var restored = ExportOptions()
        let copy = try JSONDecoder().decode(DragPreset.self,from:JSONEncoder().encode(preset))
        copy.apply(to:&restored)
        try expect(copy.valid(for:.layout) && restored.layout == opts,"恢复精确纸张尺寸")
        let old = #"{"pattern":"4 合 1","paper":"Letter","margin":23,"gap":4,"border":true,"rightToLeft":false}"#
        let legacy = try JSONDecoder().decode(LayoutOptions.self,from:Data(old.utf8))
        try expect(legacy == LayoutOptions(pattern:.four,paper:.letter,margin:23,gap:4,border:true),"兼容旧排版预设")
        try expect(PaperMeasure.parse(" １２３．５０ ") == 123.5 && PaperMeasure.parse("90,25") == 90.25,"毫米支持全角输入与逗号")
        try expect(["a4","13mm","1e2","1.2.3","nan","13.2003","-30"].allSatisfy({PaperMeasure.parse($0)==nil}),"拒绝非毫米输入")
        try expect(PaperMeasure.label(.init(width:210.00,height:296.99)) == "210 × 296.99 mm","尺寸小数")
        try expect(PaperMeasure.summary(.init(width:210.01,height:297.02)) == "A4 · 210 × 297 mm" &&
                   PaperMeasure.summary(.init(width:249.99,height:176)) == "B5 · 250 × 176 mm" &&
                   PaperMeasure.summary(.init(width:211,height:297)) == "211 × 297 mm","容差内标准纸名，保留特殊尺寸")
        for (term,paper) in [("调整纸张",LayoutPaper.a4),("Ａ５",.a5),("PDF 统一尺寸",.a4),("B5",.b5),("legal",.legal)] {
            try expect(Tool.search(term).first == .layout && Tool.sizing(term)?.paper == paper,"按纸张意图搜索 "+term)
        }
        try expect(Tool.sizing("多页合一") == nil && Tool.sizing("小册子") == nil,"保持普通拼版预设")
        let o = Tool.sizing("A5")
        let open = Desk()
        defer { open.cleanup() }
        open.load([a],as:.layout,sizing:o)
        try await BatchTests.wait(open)
        try expect(open.options.layout == o && o?.pattern == .fit && o?.margin == 0,"首页搜索纸张后导入直接单页缩放")
        var rotated = inputs[0]
        rotated.rotateClockwise()
        try o!.write([rotated],to:f("rotated.pdf"))
        let wide = try PDFEngine.dimensions(PDFEngine.load(f("rotated.pdf"))[0])
        try expect(wide.width > wide.height,"跟随手动旋转的可见页")
        for invalid in [CGSize(width:-1,height:22),CGSize(width:CGFloat.nan,height:20),CGSize(width:5081,height:10), CGSize(width:20,height:15)] {
            opts.customMM = invalid
            opts.margin = 32
            d.options.layout = opts
            try reject("非法尺寸应阻止导出") { _ = try d.job() }
            try reject("非法尺寸不应写文件") { try opts.write(inputs,to:f("rejected.pdf")) }
            try expect(DragPreset.capture(.layout,d.options) == nil && !FileManager.default.fileExists(atPath:f("rejected.pdf").path),
                       "非法尺寸不得加入预设")
        }
        print("OK  paper shortcut, portrait and landscape sources, A5, B5, Legal, exact custom millimetres, preview, presets and invalid margins")
    }
}
