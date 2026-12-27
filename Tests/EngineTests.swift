// ./test.sh engine
import AppKit
import CoreText
import ImageIO
import PDFKit
import UniformTypeIdentifiers

enum EngineTests {
    static let size = CGSize(width: 240, height: 160)
    static let quarter = CGRect(x: 0, y: 0, width: 0.5, height: 0.5)
    static let colors = [NSColor.red, NSColor.green, NSColor.blue, NSColor.yellow]

    static func quadrants(_ context: CGContext) {
        for i in colors.indices {
            context.setFillColor(colors[i].cgColor)
            context.fill(CGRect(x: (i % 2) * 120, y: (1 - i / 2) * 80, width: 120, height: 80))
        }
    }

    static func makePDF(_ url: URL) {
        var bounds = CGRect(x: 30, y: 30, width: 280, height: 200)
        let data = NSMutableData()
        let pdf = CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &bounds, nil)!
        pdf.beginPDFPage(nil)
        pdf.translateBy(x: 50, y: 50)
        quadrants(pdf)
        let line = NSAttributedString(string: "FileToolkit", attributes: [.font: NSFont.systemFont(ofSize: 16)])
        pdf.textPosition = CGPoint(x: 10, y: 95)
        CTLineDraw(CTLineCreateWithAttributedString(line), pdf)
        pdf.endPDFPage()
        pdf.closePDF()

        let doc = PDFDocument(data: data as Data)!
        let page = doc.page(at: 0)!
        page.rotation = 90
        page.setBounds(CGRect(origin: CGPoint(x: 50, y: 50), size: size), for: .cropBox)
        let annotation = PDFAnnotation(bounds: CGRect(x: 55, y: 140, width: 100, height: 30),
                                       forType: .square, withProperties: nil)
        annotation.color = .black
        page.addAnnotation(annotation)
        precondition(doc.write(to: url))
    }

    static func makeImage(_ url: URL, type: UTType, orientations: [Int]) {
        let context = CGContext(data: nil, width: 240, height: 160, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        quadrants(context)
        let dest = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, orientations.count, nil)!
        for orientation in orientations {
            CGImageDestinationAddImage(dest, context.makeImage()!, [kCGImagePropertyOrientation: orientation] as CFDictionary)
        }
        precondition(CGImageDestinationFinalize(dest))
    }

    static func check(_ sheet: Sheet, _ expected: CGSize, color: Int? = nil) throws {
        let image = try PDFEngine.preview(sheet, maxPixels: 240)
        let ratio = expected.width / expected.height
        precondition(abs(image.size.width / image.size.height - ratio) < 0.02, "Unexpected aspect ratio: \(image.size)")
        if let color {
            let rep = NSBitmapImageRep(cgImage: image.cgImage(forProposedRect: nil, context: nil, hints: nil)!)
            let actual = rep.colorAt(x: rep.pixelsWide / 2, y: rep.pixelsHigh / 4)!.usingColorSpace(.deviceRGB)!
            let desired = colors[color].usingColorSpace(.deviceRGB)!
            let diff = max(abs(actual.redComponent - desired.redComponent),
                           abs(actual.blueComponent - desired.blueComponent), abs(actual.greenComponent - desired.greenComponent))
            precondition(diff < 0.2, "Expected \(desired), saw \(actual) in \(sheet.source.lastPathComponent)")
        }
    }

    static func main() throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent("FileToolkit-\(UUID().uuidString)")
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        defer {
            if CommandLine.arguments.contains("--keep") { print(folder.path) }
            else { try? fm.removeItem(at: folder) }
        }
        func file(_ name: String) -> URL { folder.appendingPathComponent(name) }
        func save(_ pages: [Sheet], _ name: String, paper: PaperSize = .original,
                  margin: CGFloat = 0, join: JoinMode = .separate, gap: CGFloat = 0) throws -> [Sheet] {
            try PDFEngine.export(pages, to: file(name), paper: paper, margin: margin, join: join, gap: gap)
            let result = try PDFEngine.load(file(name))
            precondition(result.count == (join == .separate ? pages.count : 1))
            return result
        }

        makePDF(file("原始.pdf"))
        makeImage(file("旋转.jpg"), type: .jpeg, orientations: [6])
        makeImage(file("图.png"), type: .png, orientations: [1])
        makeImage(file("双页.tif"), type: .tiff, orientations: [1, 6])
        let source = try PDFEngine.load(file("原始.pdf"))[0]
        let photo = try PDFEngine.load(file("旋转.jpg"))[0]
        let png = try PDFEngine.load(file("图.png"))[0]
        let tiff = try PDFEngine.load(file("双页.tif"))
        makeImage(file("拍照.heic"), type: .heic, orientations: [6])
        let heic = try PDFEngine.load(file("拍照.heic"))[0]
        try check(heic, CGSize(width: 160, height: 240))
        let heicOutput = try save([heic], "HEIC.pdf")[0]
        try check(heicOutput, CGSize(width: 160, height: 240))
        precondition(tiff.count == 2)
        let original = try Data(contentsOf: source.source)
        try check(source, CGSize(width: 160, height: 240))
        try check(photo, CGSize(width: 160, height: 240))
        let crops = (0..<4).map { turn -> Sheet in
            var page = source
            page.turns = turn
            page.crop = quarter
            return page
        }
        var images = crops.map { item -> Sheet in
            var image = photo
            image.turns = item.turns
            image.crop = quarter
            return image
        }
        let croppedPDF = try save(crops, "裁剪.pdf")
        let croppedJPG = try save(images, "照片.pdf")
        for i in 0..<4 {
            let expected = i % 2 == 0 ? CGSize(width: 80, height: 120) : CGSize(width: 120, height: 80)
            let color = [2, 3, 1, 0][i]
            for sheet in [crops[i], images[i], croppedPDF[i], croppedJPG[i]] {
                try check(sheet, expected, color: color)
            }
        }
        print("OK  PDF and JPEG rotations, nonzero origin, initial rotation, crop, preview and output")

        images = [photo, png] + tiff
        _ = try save(images, "A4.pdf", paper: .a4, margin: 18)
        let a4 = PDFDocument(url: file("A4.pdf"))!
        for i in 0..<a4.pageCount {
            let bounds = a4.page(at: i)!.bounds(for: .mediaBox)
            precondition(abs(max(bounds.width, bounds.height) - 842) < 1)
            precondition(abs(min(bounds.width, bounds.height) - 595) < 1)
        }
        let mixed = try save([png, source, photo, crops[0]], "混合.pdf")
        try check(mixed[0], size)
        try check(mixed[3], CGSize(width: 80, height: 120), color: 2)
        let page = PDFDocument(url: file("混合.pdf"))!.page(at: 1)!
        precondition(page.string?.contains("FileToolkit") == true && !page.annotations.isEmpty)
        print("OK  Auto-oriented A4, TIFF frames, mixed input, vector text, PDF annotation")

        let vertical = try save([source, crops[0]], "纵向.pdf", join: .vertical, gap: 8)
        let horizontal = try save([source, crops[0]], "横向.pdf", join: .horizontal, gap: 8)
        try check(vertical[0], CGSize(width: 160, height: 488))
        try check(horizontal[0], CGSize(width: 328, height: 240))
        for item in [vertical, horizontal] {
            let doc = PDFDocument(url: item[0].source)!
            precondition(doc.string?.contains("FileToolkit") == true)
        }
        print("OK  Vertical and horizontal joins preserve text")

        do {
            _ = try save([source], "原始.pdf")
            fatalError("Expected overwrite protection")
        } catch {}
        let current = try Data(contentsOf: source.source)
        precondition(current == original)
        let locked = PDFDocument(url: source.source)!
        precondition(locked.write(to: file("加密.pdf"), withOptions: [.userPasswordOption: "test", .ownerPasswordOption: "owner"]))
        do {
            _ = try PDFEngine.load(file("加密.pdf"))
            fatalError("Expected encrypted PDF rejection")
        } catch {}
        do {
            _ = try save([Sheet(source: source.source, index: 5)], "空.pdf")
            fatalError("Expected bad page rejection")
        } catch {}
        precondition(!fm.fileExists(atPath: file("空.pdf").path))
        print("OK  Existing target, locked input, out-of-bounds index rejected")
    }
}
