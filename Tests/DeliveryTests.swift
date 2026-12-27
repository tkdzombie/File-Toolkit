import AppKit
import PDFKit

enum DeliveryTests {
    @MainActor static func run() async throws {
        let f = try TestFiles()
        let d = Desk()
        defer { f.clean(); d.cleanup() }
        let aa = f("确认书.pdf"), bb = try f.pdf("发货单.pdf",pages:2)
        EffectsTests.fixture(aa,image:true)
        let original = try Data(contentsOf:aa)
        d.load([aa,bb],as:.organize)
        try await BatchTests.wait(d)
        d.options.grouping = .perSource
        try expect(d.pages.count==4 && d.options.grouping == .perSource,"按原文件输出")
        d.options.delivery.style.quality = .compact
        d.options.delivery.style.clearProperties = true
        d.options.delivery.marked = true
        try reject("没有水印内容不能静默通过") { _ = try d.job() }
        d.options.mark.text = "内部核对用"
        d.options.mark.numbered = true
        d.options.delivery.secure = true
        d.options.password = "Doc-test-30874"
        d.options.confirmation = "different"
        try reject("拒绝密码不匹配") { _ = try d.job() }
        let invalid = ExportJob(pages:d.pages,tool:.word,options:d.options,originals:d.originals)
        let rejected = f("bad")
        try reject("命令层同样检查密码") { _ = try invalid.execute(to:rejected) { _,_ in } }
        try expect(!FileManager.default.fileExists(atPath:rejected.path),"错误设置不生成任何副本")
        d.options.confirmation = d.options.password
        let job = try d.job()
        let scratch = try Scratch()
        defer { scratch.clean() }
        let printout = try job.printProof(in:scratch)
        let proof = PDFDocument(url:printout)!
        try expect(!proof.isLocked && proof.pageCount == 4 && ChineseText.readable(proof.string ?? "").contains("内部核对用"),
                   "打印稿也有水印，但无需再次输密码")
        try await d.run(job,to:f.root,replace:false)
        d.busy = nil
        guard let output = d.result else { throw DeskError("缺少结果") }
        try expect(d.receipt == nil && d.followups.isEmpty,"不自动把加密文件交给需要读取内容的下一步")
        try expect(d.options.delivery.secure && d.options.password.isEmpty && d.options.confirmation.isEmpty,"导出后密码清空，保留密码开关")
        try reject("重复保存不得悄悄生成无密码副本") { _ = try d.job() }
        try expect(DragPreset.capture(.organize,job.options) == nil,"含水印或密码不允许记住自动拖入设置")
        d.changeTool(.crop)
        try expect(d.options.delivery == job.options.delivery,"可用的组合选项在编辑期间保留")
        d.options.password = "a private test password"
        d.options.confirmation = d.options.password
        d.changeTool(.text)
        try expect(d.options.delivery == PDFDelivery() && d.options.password.isEmpty && d.options.confirmation.isEmpty,"其他工具不沿用之前的水印及密码")
        let files = try FileManager.default.contentsOfDirectory(at:output,includingPropertiesForKeys:nil)
        try expect(files.count == 2 && files.allSatisfy({$0.pathExtension == "pdf"}),"每份输入仅生成一份最终文件")
        for file in files {
            try LocalPDF.run([file.path,"@-","--check"],stdin:Data(("--password-mode=unicode\n--password="+job.options.password+"\n").utf8),strict:true)
            guard let doc = PDFDocument(url:file), doc.isEncrypted, doc.isLocked, doc.unlock(withPassword:job.options.password) else {
                throw DeskError("无法按设置打开副本")
            }
            try expect(doc.pageCount == 2,"两份文件各两页")
            for i in 0..<2 {
                let text = ChineseText.readable(doc.page(at:i)?.string ?? "").filter { !$0.isWhitespace }
                try expect(text.contains("内部核对用") && text.contains("\(i+1)/2"),"水印和独立页码 \(text.prefix(180))")
            }
        }
        let compressed = files.first(where:{$0.lastPathComponent.contains("确认书")})!
        try expect(ExportJob.bytes(compressed) < Int64(original.count),"组合导出压缩图片")
        try expect(try Data(contentsOf:aa) == original,"源文件保持不变")
        print("OK  batch naming, final-file-only export, image optimization, watermark and numbering, password and print proof")
        try presets()
        try await styles(f)
        try previews(f)
        try await draftFlow(f)
    }

    @MainActor static func draftFlow(_ f:TestFiles) async throws {
        let d = Desk()
        defer { d.cleanup() }
        let invoice = try f.pdf("6月清单.pdf",pages:4)
        d.load([invoice],as:.organize)
        try await BatchTests.wait(d)
        d.options.range = "4,2"
        try expect(d.directory.resolvingSymlinksInPath() == f.root.resolvingSymlinksInPath(),"测试输出仅写入样本目录")
        let original = d.options
        d.openDelivery(enabling:.mark)
        guard let draft = d.deliveryDraft else { throw DeskError("没有导出设置") }
        try expect(draft.initial.delivery.marked && !d.canReceive && !d.options.delivery.marked,"快捷入口只修改草稿")
        var value = draft.initial
        value.mark.text = "只用于测试"
        d.deliveryDraft = nil
        d.finishDelivery(draft.id,value:value,export:true)
        d.resumeAfterDelivery()
        try expect(d.options == original && d.result == nil && d.canReceive && d.busy == nil,"取消不能应用之前的草稿")
        d.openDelivery(enabling:.protect)
        guard let secured = d.deliveryDraft else { throw DeskError("设置密码") }
        try expect(secured.initial.delivery.secure,"打开密码")
        d.finishDelivery(secured.id,value:secured.initial,export:true)
        try expect(d.deliveryDraft != nil && d.options == original,"空密码不能应用")
        value = secured.initial
        value.password = "invoice-2026"
        value.confirmation = value.password
        value.delivery.marked = true
        value.mark.numbered = true
        d.finishDelivery(secured.id,value:value,export:true)
        try expect(d.deliveryDraft == nil && !d.canReceive && d.options.delivery.secure,"暂缓接收文件直到关闭面板")
        d.resumeAfterDelivery()
        try await BatchTests.wait(d)
        guard let output = d.result, let pdf = PDFDocument(url:output), pdf.isLocked,
              pdf.unlock(withPassword:value.password) else { throw DeskError(d.error ?? "未生成带密码的副本") }
        try expect(pdf.pageCount == 2 && pdf.page(at:0)?.string?.contains("第 4 页") == true && pdf.page(at:1)?.string?.contains("第 2 页") == true,
                   "导出选项必须保留已选的不连续页码与顺序")
        d.quickSave()
        try expect(d.deliveryDraft?.initial.delivery.secure == true && d.busy == nil && d.error == nil,"重复保存直接进入输密码")
        d.deliveryDraft = nil
        d.sizePages()
        d.showProofSide(1)
        try expect(d.proofIndex == 1 && d.current?.index == 1,"等待重新输入密码时仍能翻阅排版")
        try reject("预览不能跳过密码校验来保存") { _ = try d.job() }
        d.reset()
        try expect(d.deliveryDraft == nil && d.canReceive,"新任务清空草稿")
        print("OK  delivery draft validation, discard, ordered selections, fast export and safe repeat")
    }

    static func previews(_ f:TestFiles) throws {
        var pages = try PDFEngine.load(f.pdf("第1份.pdf",pages:3)) + PDFEngine.load(f.pdf("第2份.pdf",pages:2))
        pages[1].turns = 1
        pages[4].crop = CGRect(x:0.06,y:0.03,width:0.9,height:0.91)
        for tool in [Tool.organize,.slice,.layout,.join,.cards,.annotate,.edit,.crop] {
            var o = ExportOptions()
            o.delivery.marked = true
            o.delivery.secure = true
            o.password = "Document-test-secret"
            o.confirmation = o.password
            o.grouping = .perSource
            o.mark.numbered = true
            o.mark.prefix = "INV-"
            o.mark.text = "预览"
            o.mark.skipCover = [.organize,.edit].contains(tool)
            o.clipToPixels = tool == .crop
            if tool == .annotate { o.delivery.style = PDFStyle(quality:.compact,imageOnly:true) }
            let job = ExportJob(pages:pages,tool:tool,options:o,originals:[:])
            let scratch = try Scratch()
            defer { scratch.clean() }
            let printed = try PDFEngine.load(job.printProof(in:scratch))
            let chosen = job.deliveryPreview(focus:pages[3].id,position:nil)
            try expect(chosen?.total == printed.count && chosen?.request.position == 1,"跨文件进入预览 \(tool)")
            try expect(job.deliveryPreview(focus:pages[0].id,position:printed.count) == nil,"不越界")
            for n in Set([0,printed.count-1,chosen!.number]) {
                guard let proof = job.deliveryPreview(focus:pages[0].id,position:n) else { throw DeskError("缺少预览页 \(n)") }
                var request = proof.request
                request.pixels = 480
                let preview = try request.render()
                let expected = try PDFEngine.preview(printed[n],maxPixels:480)
                try expect(try rgba(preview) == rgba(expected),"导出预览应和打印稿一致（文件内页码、跳过封面、纸张与裁剪） \(tool) \(n)")
            }
        }
        print("OK  exact visual proofs across grouped outputs, page numbering, skipped covers, joins, layouts, cards, slices and crops")
    }
    static func rgba(_ image:NSImage) throws -> Data {
        guard let bitmap = image.cgImage(forProposedRect:nil,context:nil,hints:nil),
              let data = bitmap.dataProvider?.data else { throw DeskError("预览为空") }
        return data as Data
    }

    @MainActor static func styles(_ f:TestFiles) async throws {
        let entry = f("签收清单.docx")
        try TextEngine.writeWord([[["确认交接完成","编号 AB-003"]]],to:entry)
        let desk = Desk()
        defer { desk.cleanup() }
        desk.load([entry],as:.word)
        try await BatchTests.wait(desk)
        try expect(desk.tool == .word && desk.pages.count == 1,desk.error ?? "Word 应载入一页")
        desk.options.delivery.marked = true
        desk.options.delivery.style.clearProperties = true
        desk.options.mark.footer = "交接人核对"
        let text = try desk.job().execute(to:f("签收单无属性.pdf")) { _,_ in }
        let body = BulkRewriteTests.value(text)
        try expect(body.contains("确认交接完成") && body.contains("AB-003") && body.contains("交接人核对"),"真实 Word 转 PDF 同时加页脚 \(body)")
        let unmarked = PDFDocument(url:try f.pdf("input.pdf",pages:2))!
        unmarked.documentAttributes = [PDFDocumentAttribute.authorAttribute:"Test Author",PDFDocumentAttribute.titleAttribute:"Private"]
        let link = PDFAnnotation(bounds:CGRect(x:50,y:211,width:92,height:48),forType:.link,withProperties:nil)
        link.url = URL(string:"https://example.com/")
        unmarked.page(at:0)!.addAnnotation(link)
        try expect(unmarked.write(to:f("元数据.pdf")),"样本")
        var sheets = try PDFEngine.load(f("元数据.pdf"))
        func make(_ options:ExportOptions,_ out:String) throws -> URL {
            try ExportJob(pages:sheets,tool:.organize,options:options,originals:[:]).execute(to:f(out+".pdf")) { _,_ in }
        }
        var settings = ExportOptions()
        settings.delivery.style.clearProperties = true
        settings.delivery.style.quality = .high
        let retained = PDFDocument(url:try make(settings,"保留链接"))!
        try expect(retained.page(at:0)?.annotations.first?.url == link.url && retained.documentAttributes?[PDFDocumentAttribute.authorAttribute] == nil &&
                   retained.documentAttributes?[PDFDocumentAttribute.titleAttribute] == nil,"清属性保留链接")
        sheets[0].turns = 1
        sheets[0].crop = CGRect(x:0.2,y:0.1,width:0.7,height:0.75)
        sheets.append(try PictureTests.sample(f("收据.png")))
        settings.delivery.style = PDFStyle(quality:.compact,imageOnly:true,clearProperties:true)
        settings.delivery.marked = true
        settings.mark.numbered = true
        settings.paper = .a4
        settings.margin = 18
        let scan = try make(settings,"扫描版")
        let scratch = try Scratch()
        defer { scratch.clean() }
        let finished = PDFDocument(url:scan)!
        let index = try PDFImages.index(scan,in:scratch)
        try expect(finished.pageCount == 3 && index.pages.count == 3,"生成扫描版")
        for i in 0..<3 {
            let out = finished.page(at:i)!
            let size = PDFEngine.visibleSize(out)
            let expected = try i == 2 ? PaperSize.a4.placement(of:PDFEngine.dimensions(sheets[i]),margin:18).paper.size : PDFEngine.dimensions(sheets[i])
            try expect(abs(size.width-expected.width)<0.05 && abs(size.height-expected.height)<0.05,"裁剪和图片纸张不变 \(size) \(expected)")
            try expect(out.annotations.isEmpty && out.numberOfCharacters == 0,"扫描版只保留可见画面 \(i)")
            let raster = index.pages[i].images
            try expect(raster.count == 1 && (1399...1401).contains(max(raster[0].width ?? 0,raster[0].height ?? 0)),"扫描版每页一张图，省空间档长边 1400")
        }
        print("OK  DOCX to marked PDF, metadata-only cleanup retaining links, image-only mixed rotated crop and A4 output")
    }

    static func presets() throws {
        var o = ExportOptions()
        let style = PDFStyle(quality:.standard,imageOnly:true,clearProperties:true)
        o.delivery.style = style
        o.password = "private123"
        o.mark.text = "private451"
        for tool in [Tool.organize,.word,.photo,.cards,.layout,.join] {
            guard let preset = DragPreset.capture(tool,o,paginate:tool == .photo) else { throw DeskError("漏存 \(tool.title)") }
            let raw = try JSONEncoder().encode(preset)
            var updated = ExportOptions()
            let restored = try JSONDecoder().decode(DragPreset.self,from:raw)
            restored.apply(to:&updated)
            try expect(restored.valid(for:tool) && restored == preset && updated.delivery.style == style,"复原画质、扫描版、清作者信息")
            try expect(!String(decoding:raw,as:UTF8.self).contains("private"),"从不保存个人内容")
        }
        try expect(DragPreset.capture(.word,ExportOptions())!.valid(for:.word),"普通设置保持兼容")
        DragPreset.capture(.organize,ExportOptions())!.apply(to:&o)
        try expect(o.delivery.style.imageOnly && o.delivery.style.clearProperties,"普通设置不撤销当前明确的隐私要求")
        o.delivery.marked = true
        try expect(DragPreset.capture(.organize,o) == nil,"水印不能被忽略")
        o.delivery.marked = false
        o.delivery.secure = true
        try expect(DragPreset.capture(.word,o) == nil,"密码不能被忽略")
        print("OK  safe opt-in styles for repeated drop, without private watermark or password")
    }
}
