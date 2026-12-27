import AppKit
import SwiftUI
import CoreText
import PDFKit

enum QuickTests {
    @MainActor static func main() async throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("FileToolkitQuick-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: dir) }
        func file(_ name: String) -> URL { dir.appendingPathComponent(name) }
        let a = file("A 带空格.pdf")
        let b = file("B %.pdf")
        for url in [a, b] {
            var box = CGRect(x: 0, y: 0, width: 500, height: 800)
            let c = CGContext(url as CFURL, mediaBox: &box, nil)!
            c.beginPDFPage(nil)
            c.textPosition = CGPoint(x: 80, y: 650)
            CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string:"测试文本 Sample",
                       attributes: [.font:NSFont.systemFont(ofSize:26)])),c)
            c.endPDFPage()
            c.closePDF()
        }
        let providers = [a,b].map { NSItemProvider(object: $0 as NSURL) }
        let files = try await FinderDrop.urls(providers)
        precondition(files.map(\.lastPathComponent) == [a,b].map(\.lastPathComponent))
        let trim = try AutoTrim.box(Sheet(source: a))
        precondition(trim.maxY < 0.3 && trim.minY > 0.08)
        let desk = Desk()
        defer { desk.reset() }
        guard desk.automatic && desk.folderPath.isEmpty else { throw DeskError("请使用独立测试环境。") }
        func wait() async throws {
            while desk.busy != nil { try await Task.sleep(for: .milliseconds(15)) }
            if let error = desk.error { throw DeskError(error) }
        }
        desk.receive(files)
        try await wait()
        precondition(desk.quickResult && desk.home)
        let merge = desk.result!
        precondition(PDFDocument(url: merge)?.pageCount == 2)
        desk.receive(files)
        try await wait()
        precondition(desk.result != merge && desk.result!.lastPathComponent.contains("(2)"))
        print("OK  file URL drops, ordering, automatic merge, unique output, trim")
        for mode in [Tool.docx, .xlsx, .pptx, .longImage, .text, .split, .compress, .searchable] {
            desk.receive([merge], as: mode)
            try await wait()
            let url = desk.result!
            precondition(desk.quickResult && fm.fileExists(atPath:url.path))
            if mode == .longImage {
                let bitmap = NSBitmapImageRep(data: try Data(contentsOf: url))!
                precondition(bitmap.pixelsHigh > 3*bitmap.pixelsWide)
            }
            if mode == .split {
                let names = try fm.contentsOfDirectory(atPath: url.path)
                precondition(names.count == 2)
            }
            print("OK  \(mode.title)  \(url.lastPathComponent)")
        }
        for mode in [Tool.crop,.mark,.organize] {
            desk.receive([a], as:mode)
            try await wait()
            precondition(!desk.home && desk.result == nil)
            desk.reset()
        }
        let receiver = HomeDrop(desk: desk, frames:[.longImage: CGRect(x: 500,y: 70,width: 100,height: 120),
            .mark: CGRect(x: 500,y: 195,width: 100,height: 120)], active:.constant(false), highlighted:.constant(nil))
        precondition(receiver.tool(at: CGPoint(x: 562,y: 133)) == .longImage)
        precondition(receiver.tool(at: CGPoint(x: 562,y: 275)) == .mark)
        print("OK  targeted drops, preview only tools, single PDF")
    }
}
