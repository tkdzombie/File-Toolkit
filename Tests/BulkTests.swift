import AppKit
import PDFKit

enum BulkTests {
    static func run() throws {
        let f = try TestFiles()
        defer { f.clean() }
        let n = Int(ProcessInfo.processInfo.environment["TOOLKIT_BULK_SIZE"] ?? "") ?? 93
        let pdf = try f.pdf("招标 50%d.pdf",pages:n)
        let all = try PDFEngine.load(pdf)
        var options = ExportOptions()
        func save(_ sheets:[Sheet]) throws -> URL {
            let job = ExportJob(pages:sheets,tool:.split,options:options,originals:[:])
            var calls = [Int]()
            let result = try job.execute(to:f.root) { count,total in
                if calls.last != count { calls.append(count) }
            }
            try expect(calls.last == job.groups.count,"完成拆分的进度")
            return result
        }
        let start = Date()
        let result = try save(all)
        let time = Date().timeIntervalSince(start)
        try expect(try FileManager.default.contentsOfDirectory(atPath:result.path).count == n,"批量拆分数量")
        for i in 1...n {
            try autoreleasepool {
                let part = result.appendingPathComponent(String(format:"招标 50%%d-%03ld.pdf",i))
                guard let doc = PDFDocument(url:part) else { throw DeskError("读取第 \(i) 份失败") }
                try expect(doc.pageCount == 1 && doc.page(at:0)?.string?.contains("第 \(i) 页")==true,"拆分页顺序 \(i)")
            }
        }
        print("OK  \(n) single-page PDFs in \(String(format:"%.3f",time))s, every page reopened")
        var use = Array(all[1..<11].reversed())
        use[5].rotateClockwise()
        use[0].crop = CGRect(x:0.03,y:0,width:0.88,height:1)
        options.splitSize = 3
        let edited = try save(use)
        let one = PDFDocument(url:edited.appendingPathComponent("招标 50%d-001.pdf"))
        let two = PDFDocument(url:edited.appendingPathComponent("招标 50%d-002.pdf"))
        let last = PDFDocument(url:edited.appendingPathComponent("招标 50%d-004.pdf"))
        try expect(one?.pageCount == 3 && (one?.page(at:0)?.bounds(for:.cropBox).width ?? 1000) < 319, "拆分保留裁剪")
        try expect(two?.page(at:2)?.rotation == 90, "拆分保留旋转")
        try expect(last?.pageCount == 1 && last?.page(at:0)?.string?.contains("第 2 页") == true,"末份余页")
    }
}
