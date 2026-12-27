import CoreGraphics
import Foundation

/// Page dictionaries are often shared. Only follow `Do` operators from the
/// requested page and its nested forms. Never dump an entire resource table.
/// The caller retains the CGPDFDocument throughout traversal and decoding.
final class PDFResourceReader {
    private let table:CGPDFOperatorTableRef
    private var images = [CGPDFStreamRef]()
    private var visited = Set<CGPDFStreamRef>()
    private var depth = 0
    private var remaining = 120_000
    private var failure:Error?
    private var inherited:CGPDFDictionaryRef?

    init() throws {
        guard let value = CGPDFOperatorTableCreate() else { throw DeskError("不能创建 PDF 图片读取器。") }
        table = value
        CGPDFOperatorTableSetCallback(table,"Do") { scanner, raw in
            guard let raw else { return }
            let worker = Unmanaged<PDFResourceReader>.fromOpaque(raw).takeUnretainedValue()
            do { try worker.follow(scanner) }
            catch {
                worker.failure = error
                CGPDFScannerStop(scanner)
            }
        }
    }
    deinit { CGPDFOperatorTableRelease(table) }

    func images(on page:CGPDFPage) throws -> [CGPDFStreamRef] {
        images.removeAll(keepingCapacity:true)
        visited.removeAll(keepingCapacity:true)
        remaining = 120_000
        failure = nil
        inherited = page.getDictionary("Resources")
        defer { inherited = nil }
        let stream = CGPDFContentStreamCreateWithPage(page)
        defer { CGPDFContentStreamRelease(stream) }
        try scan(stream)
        return images
    }
    private func scan(_ stream:CGPDFContentStreamRef) throws {
        let scanner = CGPDFScannerCreate(stream,table,Unmanaged.passUnretained(self).toOpaque())
        defer { CGPDFScannerRelease(scanner) }
        let ok = CGPDFScannerScan(scanner)
        if let failure { throw failure }
        if !ok { throw DeskError("无法读取 PDF 页面绘图内容。") }
    }
    private func follow(_ scanner:CGPDFScannerRef) throws {
        try Task.checkCancellation()
        remaining -= 1
        guard remaining >= 0 && depth <= 20 else { throw DeskError("页面内嵌资源过多，请先转为整页图片。") }
        let parent = CGPDFScannerGetContentStream(scanner)
        var name:UnsafePointer<CChar>?, subtype:UnsafePointer<CChar>?, stream:CGPDFStreamRef?
        guard CGPDFScannerPopName(scanner,&name), let name,
              let object = CGPDFContentStreamGetResource(parent,"XObject",name),
              CGPDFObjectGetValue(object,.stream,&stream), let stream,
              visited.insert(stream).inserted, let dict = CGPDFStreamGetDictionary(stream),
              CGPDFDictionaryGetName(dict,"Subtype",&subtype),let subtype else { return }
        var optional:CGPDFObjectRef?
        if CGPDFDictionaryGetObject(dict,"OC",&optional) { return }
        switch String(cString:subtype) {
        case "Form":
            var resources:CGPDFDictionaryRef?
            CGPDFDictionaryGetDictionary(dict,"Resources",&resources)
            let prior = inherited
            guard let local = resources ?? prior else { return }
            inherited = local
            let form = CGPDFContentStreamCreateWithStream(stream,local,parent)
            depth += 1
            defer { inherited = prior; depth -= 1; CGPDFContentStreamRelease(form) }
            try scan(form)
        case "Image": images.append(stream)
        default: break
        }
    }
}
