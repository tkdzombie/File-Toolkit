import AppKit
import PDFKit
import CoreText

struct TextTests {
    static func main() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("FileToolkitText-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let native = root.appendingPathComponent("Native.pdf")
        let png = root.appendingPathComponent("Picture.png")
        let scan = root.appendingPathComponent("Scan.pdf")
        let output = root.appendingPathComponent("Result.pdf")
        let word = root.appendingPathComponent("Editable.docx")
        func draw(_ context: CGContext) {
            for (x, y, value) in [(35, 325, "商品名称"),(360, 325, "数量"),(35, 235, "苹果"),(360, 235, "234"), (35, 90, "Hidden Sample")] {
                let line = CTLineCreateWithAttributedString(NSAttributedString(string: value, attributes: [.font:NSFont(name:"PingFangSC-Regular",size:29)!]))
                context.textPosition = CGPoint(x:x, y:y)
                CTLineDraw(line, context)
            }
        }
        var box = CGRect(x: 0, y: 0, width: 600, height: 400)
        let pdf = CGContext(native as CFURL, mediaBox: &box, nil)!
        pdf.beginPDFPage(nil)
        draw(pdf)
        pdf.endPDFPage()
        pdf.closePDF()
        let bitmap = CGContext(data:nil, width:1800,height:1200,bitsPerComponent:8,bytesPerRow:0,
                               space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
        bitmap.scaleBy(x:3, y:3)
        bitmap.setFillColor(CGColor(gray:1, alpha:1))
        bitmap.fill(box)
        draw(bitmap)
        let image = bitmap.makeImage()!
        try NSBitmapImageRep(cgImage:image).representation(using:.png, properties:[:])!.write(to: png)
        let second = CGContext(scan as CFURL, mediaBox: &box, nil)!
        second.beginPDFPage(nil)
        second.draw(image, in:box)
        second.endPDFPage()
        second.closePDF()

        let first = Sheet(source:native)
        let photo = Sheet(source:png)
        let scanned = Sheet(source:scan)
        var cropped = first
        cropped.crop = CGRect(x:0,y:0,width:1,height:0.5)
        let cells = try TextEngine.rows(first)
        print(cells)
        precondition(cells.first == ["商品名称","数量"] && cells[1] == ["苹果","234"])
        let text = try TextEngine.text([cropped])
        print("Cropped",text)
        precondition(!text.contains("Hidden") && text.contains("苹果"))
        var rotated = first
        rotated.turns = 1
        rotated.crop = CGRect(x: 0.5, y: 0, width: 0.5, height: 1)
        let rotatedText = try TextEngine.text([rotated])
        precondition(rotatedText == text)
        var cropImage = photo
        cropImage.crop = cropped.crop
        let imageText = try TextEngine.text([cropImage])
        precondition(imageText.contains("苹果") && !imageText.contains("Hidden"))
        let ocr = try TextEngine.text([photo])
        print("Recognized",ocr)
        precondition(ocr.contains("商品") && ocr.contains("Sample"))
        try TextEngine.searchable([first, photo, scanned, cropped], to: output)
        let result = PDFDocument(url:output)!
        precondition(result.pageCount == 4)
        for i in 0..<4 {
            let page = result.page(at:i)?.string ?? ""
            print(i, page)
            precondition(page.contains("商品") && (page.contains("Hidden") == (i != 3)))
        }
        try TextEngine.docx([first, photo], to: word)
        let roundtrip = try NSAttributedString(url:word, options:[.documentType:NSAttributedString.DocumentType.officeOpenXML], documentAttributes:nil)
        print(roundtrip.string)
        precondition(roundtrip.string.contains("商品名称") && roundtrip.string.contains("苹果"))
        for operation in [{ try TextEngine.docx([first], to: word) }, { try TextEngine.searchable([first], to: output) }] {
            do {try operation(); fatalError("Overwrote existing file")} catch {}
        }
    }
}
