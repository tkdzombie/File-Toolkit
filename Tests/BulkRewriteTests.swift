import AppKit
import CoreText
import PDFKit

enum BulkRewriteTests {
    static func stamp(_ ctx:CGContext,_ text:String,_ y:Int,x:Int = 40) {
        ctx.textPosition = CGPoint(x:x,y:y)
        CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string:text,attributes:[
            .font:NSFont(name:"Helvetica",size:20)!, .foregroundColor:NSColor(srgbRed:0.1,green:0.3,blue:0.5,alpha:1)
        ])),ctx)
    }
    static func value(_ url:URL)->String {
        ChineseText.readable(PDFDocument(url:url)?.string ?? "").filter { !$0.isWhitespace }
    }
    @MainActor static func run() async throws {
        let f = try TestFiles()
        defer { f.clean() }
        let pdf = try f.pdf("two.pdf") { c,_ in
            stamp(c,"A80",425); stamp(c,"keep",360); stamp(c,"B80",210)
        }
        let changes = try f.pdf("replacement.pdf",pages:2) { c,i in
            stamp(c,i == 0 ? "A96":"B96",i == 0 ? 425:210)
        }
        let layer = try EditableContent(Sheet(source:pdf))
        try expect(layer.items.compactMap(\.text) == ["A80","keep","B80"],"multi item fixture")
        let keys = [layer.items[0],layer.items[2]].map { $0.indices.map(String.init).joined(separator:",") }
        let out = f("out.pdf")
        try LocalPDF.run(["batch",pdf.path,keys.joined(separator:";"),out.path,changes.path],helper:.editor,strict:true)
        try expect(value(out)=="A96keepB96" && value(pdf)=="A80keepB80","批量改原文，保留未选中的字和顺序")
        for bad in [keys[0],keys[1]+";"+keys[0],keys[0]+";"+keys[0],"0;;2","0,;2","0x;2","0;2;","0;99999"] {
            try reject("无效分组 \(bad)") {
                try LocalPDF.run(["batch",pdf.path,bad,f("bad.pdf").path,changes.path],helper:.editor,strict:true)
            }
            try expect(!FileManager.default.fileExists(atPath:f("bad.pdf").path),"无效分组不可写出部分结果")
        }
        print("OK  native multi-replacement, original order and rejection of incomplete groups")
        let source = f("中文.pdf")
        ContentRunTests.label(source)
        for turns in 0..<4 {
            var page = Sheet(source:source)
            page.turns = turns
            page.crop = CGRect(x:0.033,y:0.037,width:0.94,height:0.92)
            let layer = try EditableContent(page)
            let dest = f("更新单据 \(turns).pdf")
            let edits = [layer.items[0].id:"档案袋",layer.items[2].id:"牛皮纸盒",layer.items[3].id:"234"]
            try layer.write(replacements:edits,to:dest)
            let text = value(dest)
            try expect(text=="档案袋数量牛皮纸盒234AB","页面部分替换后原生文字与顺序 \(text)")
            try reject("意外覆盖已有文件") { try layer.write(replacements:edits,to:dest) }
            let bad = f("bad.pdf")
            try reject("任意一条失败应整体退出") {
                try layer.write(replacements:[layer.items[0].id:"档案袋",layer.items[2].id:"invalid\ntext"],to:bad)
            }
            try expect(!FileManager.default.fileExists(atPath:bad.path),"半成品不能写到目标")
        }
        print("OK  multiple replacements on trimmed and rotated pages, CJK and numbers")
        let term = "AB"
        let multi = try f.pdf("多处同名.pdf",pages:3) { c,i in
            stamp(c,"AB1 ab2 \(i+1)",425)
            stamp(c,"AB3",360)
            stamp(c,"Read only \(i+1)",210)
        }
        let desk = Desk()
        defer { desk.cleanup() }
        desk.load([multi],as:.find)
        try await BatchTests.wait(desk)
        let initial = desk.pages
        desk.find.term = term
        desk.find.replacement = "XY"
        desk.searchPages()
        try await BatchTests.wait(desk)
        try expect(desk.find.hits.count==9,"九处结果 \(desk.find.hits.count)")
        desk.nextHit(4)
        desk.applyFound(.rewrite,all:false,original:true)
        try await BatchTests.wait(desk)
        try expect(desk.error == nil && desk.index == 1 && desk.pages[1].notes.isEmpty,
                   "修改当前项 \(desk.error ?? "未选中")")
        try expect(value(desk.pages[1].source)=="AB1XY22AB3Readonly2","同一文字对象只改第二处 \(value(desk.pages[1].source))")
        try expect(desk.pages[0].id==initial[0].id && desk.pages[2].id==initial[2].id,"其他页面原样保留")
        desk.undo()
        try expect(desk.pages.map(\.id)==initial.map(\.id),"单次撤销")
        desk.rotate(desk.pages[2].id)
        desk.setCrop(CGRect(x:0.04,y:0.03,width:0.92,height:0.96),for:desk.pages[2].id)
        desk.options.range = "3,1"
        desk.searchPages()
        try await BatchTests.wait(desk)
        let before = desk.pages, prior = desk.history.count
        try expect(desk.find.hits.count==6,"四处文本框，六处命中 \(desk.find.hits.count)")
        desk.applyFound(.rewrite,all:true,original:true)
        try await BatchTests.wait(desk)
        try expect(desk.error == nil && desk.pages[1].id == before[1].id && desk.history.count == prior+1,
                   "批量在指定页面上生效 \(desk.error ?? "状态")")
        let revised = desk.pages
        try expect(revised[2].crop == before[2].crop && revised[2].fileGroup == multi && revised[2].originalIndex == 2,"保留页码和选框")
        try expect(desk.index == 2 && desk.find.hits.isEmpty,"定位和清理失效对象")
        let exported = try desk.job().execute(to:f("native.pdf")) { _,_ in }
        let text = value(exported)
        try expect(text == "XY1XY23XY3Readonly3XY1XY21XY3Readonly1","按指定范围导出 \(text)")
        try expect(!value(multi).contains("XY"),"保留源文档")
        desk.undo()
        try expect(desk.pages.map(\.id)==before.map(\.id),"整批撤销")
        desk.redo()
        try expect(desk.pages.map(\.id)==revised.map(\.id),"整批重做")
        print("OK  current hit in one text run, range, rotated crop, non-raster output and grouped undo")

        desk.reset()
        desk.load([source],as:.find)
        try await BatchTests.wait(desk)
        desk.find.term = "件夹"
        desk.find.replacement = "本箱"
        desk.searchPages()
        try await BatchTests.wait(desk)
        try expect(desk.find.hits.count==1,"CJK substring")
        desk.applyFound(.rewrite,all:true,original:true)
        try await BatchTests.wait(desk)
        try expect(desk.error == nil && value(desk.pages[0].source).hasPrefix("文本箱数量"),"中文替换要保留拆开的前缀 \(desk.error ?? "")")
        desk.reset()
        let invalid = try f.pdf("重叠.pdf",pages:2) { c,i in
            stamp(c,"Project 2026",425)
            if i==1 { stamp(c,"Project 2026",425) }
        }
        desk.load([invalid],as:.find)
        try await BatchTests.wait(desk)
        desk.find.term = "2026"
        desk.find.replacement = "2027"
        desk.searchPages()
        try await BatchTests.wait(desk)
        let invalidIDs = desk.pages.map(\.id)
        let historyCount = desk.history.count
        let fm = FileManager.default
        func scratch() -> [String] {
            (try? fm.contentsOfDirectory(atPath:desk.temp.path))?.sorted() ?? []
        }
        let paths = scratch()
        try expect(Set(desk.find.hits.map(\.page)).count==2,"重叠场景需命中两页")
        desk.applyFound(.rewrite,all:true,original:true)
        try await BatchTests.wait(desk)
        try expect(desk.error?.contains("第 2 页") == true && desk.pages.map(\.id) == invalidIDs &&
                   desk.history.count == historyCount && scratch() == paths,"第二页不确定，整批回退 \(desk.error ?? "成功")")
        desk.error = nil
        desk.reset()
        let lots = try f.pdf("取消.pdf",pages:12) { c,i in stamp(c,"AB CODE \(i)",425) }
        desk.load([lots],as:.find)
        try await BatchTests.wait(desk)
        desk.find.term = term
        desk.find.replacement = "CD"
        desk.searchPages()
        try await BatchTests.wait(desk)
        let ids = desk.pages.map(\.id)
        let fresh = scratch()
        desk.applyFound(.rewrite,all:true,original:true)
        while desk.busy != nil && !desk.canCancel { await Task.yield() }
        try await Task.sleep(for:.milliseconds(50))
        desk.cancel()
        try await BatchTests.wait(desk)
        try expect(desk.error==nil && desk.pages.map(\.id)==ids && !desk.find.hits.isEmpty && scratch()==fresh,"停止不保留半成品")
        try Data([1,2,3]).write(to:lots,options:.atomic)
        desk.applyFound(.rewrite,all:true,original:true)
        try await BatchTests.wait(desk)
        try expect(desk.error != nil && desk.pages.map(\.id)==ids && scratch()==fresh,"查找后源文件改变")
        print("OK  CJK fragments, overlapping fields, page-level rollback, cancellation, source change and cleanup")
    }
}
