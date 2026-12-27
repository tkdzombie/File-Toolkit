import AppKit
import PDFKit

enum SizeSplitTests {
    static func sample(_ f:TestFiles,name:String = "扫描.pdf",count:Int=9,huge:Int? = nil) throws -> URL {
        try f.pdf(name,pages:count) { c,i in
            var seed = UInt32(i+154)
            let side = huge == i ? 350 : 108
            let bytes = Data((0..<(side*side*3)).map { _ -> UInt8 in
                seed = seed &* 1_664_525 &+ 1_013_904_223
                return UInt8(seed >> 24)
            })
            let source = CGDataProvider(data:bytes as CFData)!
            let image = CGImage(width:side,height:side,bitsPerComponent:8,bitsPerPixel:24,bytesPerRow:side*3,
                                space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGBitmapInfo(rawValue:0),
                                provider:source,decode:nil,shouldInterpolate:false,intent:.defaultIntent)!
            c.draw(image,in:CGRect(x:32,y:70,width:270,height:270))
            BulkRewriteTests.stamp(c,"Page \(i+1)",420)
        }
    }
    static func verify(_ output:URL,names:[String],limit:Int,order:[Int]) throws {
        try expect(output.hasDirectoryPath && !names.isEmpty,"按体积拆分应该返回结果文件夹与有序清单")
        let contents = try FileManager.default.contentsOfDirectory(atPath:output.path)
        try expect(Set(contents)==Set(names),"没有试探文件和漏记文件")
        var texts = [String]()
        for name in names {
            let url = output.appendingPathComponent(name)
            let n = ExportJob.bytes(url)
            try expect(n>0 && n<=limit,"每份不得超限 \(name) \(n)")
            guard let doc = PDFDocument(url:url) else { throw DeskError("生成无效 PDF") }
            for i in 0..<doc.pageCount {
                guard let text = doc.page(at:i)?.string else { throw DeskError("丢失原文字层") }
                texts.append(text.trimmingCharacters(in:.whitespacesAndNewlines))
            }
        }
        try expect(texts == order.map { "Page \($0)" },"核对页数顺序与可选文字 \(texts)")
    }
    @MainActor static func run() async throws {
        let f = try TestFiles()
        defer { f.clean() }
        let url = try sample(f)
        let initial = try Data(contentsOf:url)
        let sheets = try PDFEngine.load(url)
        var options = ExportOptions()
        options.splitMode = .bytes
        options.splitLimitKB = 100
        let job = ExportJob(pages:sheets,tool:.split,options:options,originals:[:])
        try expect(job.producesFolder && (try job.automaticDestination(in:f.root)) == f.root,"按体积拆分总是导出到新文件夹")
        var names = [String](), progress = [Int]()
        let out = try job.execute(to:f.root,ordered:{ names = $0 }) { n,_ in progress.append(n) }
        try verify(out,names:names,limit:100_000,order:Array(1...9))
        let sizes = names.map { ExportJob.bytes(out.appendingPathComponent($0)) }
        try expect(names.count==5 && names.first=="扫描-001.pdf" && names.last=="扫描-005.pdf","每份两页，保留最后单页 \(names) \(sizes)")
        try expect(progress.last == 9 && progress.sorted() == progress,"按完成页数更新进度")
        try expect(try Data(contentsOf:url) == initial,"原件不变")
        print("OK  measured byte ceiling, lossless native text, no extra trial files, ordered receipt and progress")
        var shuffled = [8,2,6,1,7].map { sheets[$0] }
        shuffled[1].rotateClockwise()
        shuffled[2].crop = CGRect(x:0.05,y:0.03,width:0.92,height:0.91)
        let changed = ExportJob(pages:shuffled,tool:.split,options:options,originals:[:])
        let selected = try changed.execute(to:f.root,ordered:{ names = $0 }) { _,_ in }
        try verify(selected,names:names,limit:100_000,order:[9,3,7,2,8])
        let read = try names.flatMap { try PDFEngine.load(selected.appendingPathComponent($0)) }
        for (page,actual) in zip(shuffled,read) {
            let a = try PDFEngine.dimensions(page), b = try PDFEngine.dimensions(actual)
            try expect(abs(a.width-b.width)<0.05 && abs(a.height-b.height)<0.05,"保留页面旋转和裁剪")
        }
        print("OK  explicit page sequence, cropping and rotation before splitting")
        let single = try f.pdf("小文件.pdf",pages:1)
        let combined = ExportJob(pages:try PDFEngine.load(single)+sheets,tool:.split,options:options,originals:[:])
        let folder = try combined.execute(to:f.root,ordered:{ names = $0 }) { _,_ in }
        try expect(names.count == 6 && names[0] == "小文件-001.pdf" && names[1]=="扫描-001.pdf","多文件独立分份和计数")
        try expect(try Data(contentsOf:folder.appendingPathComponent(names[0])) == Data(contentsOf:single),"未超限的完整文件无需二次编码")
        try expect(folder != selected && folder != out,"结果互不覆盖")
        let huge = try sample(f,name:"超限.pdf",count:5,huge:3)
        let late = ExportJob(pages:try PDFEngine.load(single)+PDFEngine.load(huge),tool:.split,options:options,originals:[:])
        let before = Set(try FileManager.default.contentsOfDirectory(atPath:f.root.path))
        var message = "", announced = false
        do { _ = try late.execute(to:f.root,ordered:{ _ in announced = true }) { _,_ in } }
        catch { message = error.localizedDescription }
        try expect(!announced && message.contains("超限.pdf") && message.contains("第 4 页"),"指出超限的文件与页码 \(message)")
        try expect(try Set(FileManager.default.contentsOfDirectory(atPath:f.root.path)) == before,"晚到的超限输入使整批回退")
        print("OK  independent sources, byte-identical small file, collisions and atomic rollback on an oversized fourth page")
        let cancelled = await Task.detached {
            do {
                _ = try job.execute(to:f.root) { n,_ in
                    if n > 1 { withUnsafeCurrentTask { $0?.cancel() } }
                }
            } catch is CancellationError { return true }
            catch { return false }
            return false
        }.value
        try expect(cancelled && (try Set(FileManager.default.contentsOfDirectory(atPath:f.root.path))) == before,
                   "取消后无残留文件")
        let separate = f("修改中.pdf")
        try initial.write(to:separate)
        let moving = ExportJob(pages:try PDFEngine.load(separate),tool:.split,options:options,originals:[:])
        let here = Set(try FileManager.default.contentsOfDirectory(atPath:f.root.path))
        try reject("正在修改的文件禁止提交") {
            _ = try moving.execute(to:f.root) { n,total in
                if n==total { try? Data("modified".utf8).write(to:separate,options:.atomic) }
            }
        }
        try expect(try Set(FileManager.default.contentsOfDirectory(atPath:f.root.path)) == here,"改动原件时也要回滚")
        let forms = f("表单.pdf")
        try FormTests.sample(forms)
        let report = f("report")
        let parts = f("copies")
        try LocalPDF.run(["parts",forms.path,"100000000",parts.path],output:report,helper:.composer,strict:true)
        let old = try FormDraft.read(PDFEngine.load(forms))
        let new = try FormDraft.read(PDFEngine.load(parts.appendingPathComponent("0.pdf")))
        try expect(!old.fields.isEmpty && old.fields.map(\.name) == new.fields.map(\.name),"副本字段关联")
        print("OK  cancellation, source substitution during output and intact form field mapping")
        for kb in [0,-1,1_000_001,Int.max] {
            options.splitLimitKB = kb
            let invalid = ExportJob(pages:sheets,tool:.split,options:options,originals:[:])
            try reject("应当拒绝无效 KB") { _ = try invalid.execute(to:f.root){ _,_ in } }
            try expect(DragPreset.capture(.split,options) == nil,"无效上限不能加入预设")
        }
        let suite = "FileToolkit.test.bytes."+UUID().uuidString
        let store = UserDefaults(suiteName:suite)!
        defer { store.removePersistentDomain(forName:suite) }
        let desk = Desk(presetStore:store)
        defer { desk.cleanup() }
        desk.load([url],as:.split)
        try await BatchTests.wait(desk)
        desk.options.splitMode = .bytes
        desk.options.splitLimitKB = 100
        desk.options.range = "1,3"
        desk.savePreset()
        let next = Desk(presetStore:store)
        defer { next.cleanup() }
        next.receive([url],as:.split)
        try await BatchTests.wait(next)
        guard let receipt = next.receipt, let output = next.result else { throw DeskError(next.error ?? "没有生成预设结果") }
        try receipt.validate()
        try expect(next.quickResult && next.home && receipt.files.count == 5,"使用上限预设，忽略旧页码范围")
        try verify(output,names:receipt.files.map(\.lastPathComponent),limit:100_000,order:Array(1...9))
        print("OK  size preset persistence, fresh drop, invalid limits and reusable receipt")
    }
}
