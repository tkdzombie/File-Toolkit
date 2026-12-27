import AppKit
import PDFKit

enum WorkflowTests {
    @MainActor static func main() async throws {
        let fm = FileManager.default
        let directory = fm.temporaryDirectory.appendingPathComponent("文档测试-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: directory) }
        func path(_ name: String) -> URL { directory.appendingPathComponent(name) }
        let order = try PageSelection.parse("3，1-2,2", count: 3)
        precondition(order == [2, 0, 1])
        for invalid in ["0", "-2", "1,3,", "3-1", "1-9", "2--3"] {
            precondition((try? PageSelection.parse(invalid, count: 3)) == nil)
        }
        let desk = Desk()
        defer { desk.cleanup() }
        let word = path("测试.docx")
        let attributed = NSAttributedString(string: "文档中文测试", attributes: [.font: NSFont.systemFont(ofSize: 19)])
        let docx = try attributed.data(from: NSRange(location: 0, length: attributed.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.officeOpenXML])
        try docx.write(to: word)
        let photo = path("测试.jpg")
        let b = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 260, pixelsHigh: 150, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let context = NSGraphicsContext(bitmapImageRep: b)!.cgContext
        context.setFillColor(NSColor.systemGreen.cgColor); context.fill(.init(x: 0, y: 0, width: 260, height: 150))
        try b.representation(using: .jpeg, properties: [:])!.write(to: photo)
        func ready() async throws {
            while desk.busy != nil { try await Task.sleep(for: .milliseconds(30)) }
            if let error = desk.error { throw DeskError(error) }
        }
        func export(_ target: URL) async throws -> URL {
            desk.save(try desk.job(), to: target)
            try await ready()
            return desk.result!
        }
        desk.load([word])
        try await ready()
        precondition(desk.tool == .word && desk.pages.count == 1)
        let pdf = try await export(path("文档.pdf"))
        precondition(PDFDocument(url: pdf)?.string?.contains("文档中文测试") == true)
        print("OK  Chinese Word import/export")
        desk.reset()
        desk.load([photo, photo])
        try await ready()
        precondition(desk.tool == .photo)
        desk.options.paper = .a4
        desk.options.margin = 12
        let a4 = try await export(path("照片.pdf"))
        let a4PDF = PDFDocument(url: a4)!
        precondition(a4PDF.pageCount == 2 && abs(a4PDF.page(at:0)!.bounds(for:.mediaBox).width - 842) < 1)
        print("OK  two JPEGs -> A4 PDF")
        desk.reset()
        desk.load([pdf, photo, a4, word])
        try await ready()
        precondition(desk.pages.count == 5 && desk.tool == .organize)
        let first = desk.pages[0].id
        desk.move(first, to: 2)
        precondition(desk.pages[2].id == first)
        desk.undo()
        precondition(desk.pages[0].id == first)
        desk.setCrop(CGRect(x: 0.1, y: 0.25, width: 0.6, height: 0.55), for: first)
        desk.cropAll()
        desk.rotate(first)
        precondition(abs(desk.pages[0].crop.minX - 0.2) < 0.001)
        desk.options.range = "1,3-5"
        let merged = try await export(path("合并.pdf"))
        precondition(PDFDocument(url: merged)?.pageCount == 4)
        let orig = try Data(contentsOf: pdf)
        do {
            _ = try desk.job().execute(to: pdf) { _,_ in }
            fatalError("overwrote input")
        } catch {}
        let after = try Data(contentsOf: pdf)
        precondition(orig == after)
        desk.options.range = ""
        desk.changeTool(.join)
        desk.options.gap = 12
        let combined = try await export(path("合并.pdf"))
        precondition(PDFDocument(url: combined)?.pageCount == 1)
        print("OK  mixed merge, undo, rotation, crop, selection, original protection, join")
        desk.changeTool(.raster)
        desk.options.pixels = 1200
        var previous: URL?
        for type in PictureFormat.allCases {
            desk.options.format = type
            let folder = try await export(directory)
            let files = try fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            precondition(folder != previous && files.count == 5)
            previous = folder
            for file in files {
                let info = NSBitmapImageRep(data: try Data(contentsOf: file))!
                precondition(max(info.pixelsWide, info.pixelsHigh) == 1200)
            }
        }
        desk.changeTool(.organize)
        desk.options.grouping = .perSource
        let batch = try await export(directory)
        let names = try fm.contentsOfDirectory(atPath: batch.path)
        precondition(names.count == 4 && names.contains("测试-裁剪 (2).pdf"))
        desk.options.grouping = .perPage
        let separate = try await export(directory)
        let files = try fm.contentsOfDirectory(at: separate, includingPropertiesForKeys: nil)
        precondition(files.count == 5 && files.allSatisfy { PDFDocument(url: $0)?.pageCount == 1 })
        print("OK  JPG/PNG, per-source batching with duplicate names, splitting to pages")
    }
}
