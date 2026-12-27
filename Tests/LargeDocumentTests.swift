import AppKit
import PDFKit

enum LargeDocumentTests {
    static func run() throws {
        let f = try TestFiles()
        defer { f.clean() }
        let n = min(5_000,max(13,Int(ProcessInfo.processInfo.environment["TOOLKIT_BULK_SIZE"] ?? "") ?? 91))
        let pdf = try f.pdf("装订稿.pdf",pages:n)
        let all = try PDFEngine.load(pdf)
        var repeated = all[0].duplicate()
        repeated.rotateClockwise()
        let before = try TextEngine.boxes(all[0])
        let start = Date()
        let output = try TextEngine.grids(all)
        let seconds = Date().timeIntervalSince(start)
        try expect(output.count == n,"多页识别输出张数")
        for (i,rows) in output.enumerated() {
            let flat = rows.flatMap { $0 }.joined().filter { !$0.isWhitespace }
            try expect(flat.contains("第\(i+1)页"),"正文错页 \(i+1)")
        }
        print("OK  \(n) native pages in \(String(format:"%.3f",seconds))s, all source page numbers matched")
        let pair = [repeated, all[0], repeated.duplicate(), all[0].duplicate()]
        let rotated = try TextEngine.grids(pair)
        try expect(rotated[0] == rotated[2] && rotated[1] == output[0] && rotated[3] == output[0],"重复页不可累积旋转角度")
        let result = f("重复页面.pdf")
        try TextEngine.searchable(pair,to:result)
        guard let pages = PDFDocument(url:result) else { throw DeskError("读取重复页面失败") }
        try expect((0..<4).map { pages.page(at:$0)?.rotation } == [90,0,90,0],"可搜索副本的转向不一致")
        let after = try TextEngine.boxes(all[0])
        try expect(before.map(\.rect) == after.map(\.rect) && before.map(\.text) == after.map(\.text),"重复处理前后结果应该一致")
        let f2 = try f.pdf("另一份.pdf",pages:2)
        let extra = try PDFEngine.load(f2)
        let mixed = try TextEngine.grids([all[0],extra[0],all[1],extra[1]])
        for (idx,rows) in mixed.enumerated() {
            try expect(rows.flatMap{$0}.joined().contains(idx%2 == 0 ? "装订稿" : "另一份"),"混合文档串页")
        }
        print("OK  independent rotations, original boxes and interleaved files")
    }
}
