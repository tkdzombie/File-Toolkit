import AppKit

enum AutoTrim {
    // Work in visible, top-left coordinates, including the source's page rotation.
    static func box(_ page: Sheet) throws -> CGRect {
        try content(page,files:.init()) ?? page.crop
    }
    private static func content(_ page:Sheet,files:PDFEngine.Documents) throws -> CGRect? {
        let preview = try PDFEngine.preview(page, maxPixels:950,files:files)
        guard let image = preview.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let w = image.width, h = image.height
        var data = [UInt8](repeating: 255, count: w*h)
        data.withUnsafeMutableBytes { bytes in
            if let ctx = CGContext(data: bytes.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                   bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0) {
                ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            }
        }
        var columns = [Int](repeating: 0, count: w), rows = [Int](repeating: 0, count: h)
        for y in 0..<h {
            if y.isMultiple(of:64) { try Task.checkCancellation() }
            for x in 0..<w where data[y*w+x] < 224 {
                rows[y] += 1
                columns[x] += 1
            }
        }
        guard rows.contains(where: { $0 >= 3 }) || columns.contains(where: { $0 >= 3 }) else { return nil }
        func limits(_ counts: [Int],origin:CGFloat,length:CGFloat) -> (CGFloat, CGFloat) {
            guard let a = counts.firstIndex(where: { $0 >= 3 }), let b = counts.lastIndex(where: { $0 >= 3 }),
                  b > a else { return (origin,origin+length) }
            let n = CGFloat(counts.count)
            return (origin + max(0, CGFloat(a)/n * length - 0.018),
                    origin + min(length, CGFloat(b+1)/n * length + 0.018))
        }
        let prior = page.crop
        let (left,right) = limits(columns,origin:prior.minX,length:prior.width)
        let (top,bottom) = limits(rows,origin:prior.minY,length:prior.height)
        if left == prior.minX && right == prior.maxX && top == prior.minY && bottom == prior.maxY { return prior }
        return CGRect(x:left,y:top,width:right-left,height:bottom-top).intersection(prior)
    }

    static func detect(_ sheets:[Sheet],uniform:Bool) throws -> [CGRect] {
        let snapshot = try InputSnapshot(sheets)
        let files = PDFEngine.Documents()
        var common = CGRect.null
        var values = [CGRect]()
        for sheet in sheets {
            try Task.checkCancellation()
            let rect = try autoreleasepool {try content(sheet,files:files)}
            if let rect { common = common.union(rect) }
            values.append(rect ?? sheet.crop)
        }
        try snapshot.validate()
        guard uniform && !common.isEmpty else { return values }
        return sheets.map { page in
            let selected = page.crop.intersection(common)
            return selected.isEmpty ? page.crop : selected
        }
    }
}

extension Desk {
    func trim(all: Bool, uniform:Bool = false) {
        guard current != nil, busy == nil else { return }
        let indices:[Int]
        do { indices = all ? try PageSelection.parse(options.range,count:pages.count) : [index] }
        catch { self.error = error.localizedDescription; return }
        let input = indices.map { pages[$0] }
        busy = "检测白边…"
        Task {
            defer { busy = nil }
            do {
                let boxes = try await background {
                    try AutoTrim.detect(input,uniform:uniform)
                }
                guard input.indices.contains(where: { input[$0].crop != boxes[$0] }) else {
                    toast("没有检测到更多白边"); return
                }
                checkpoint()
                var adjusted = pages
                for (i,box) in zip(indices,boxes) { adjusted[i].crop = box }
                pages = adjusted
            } catch is CancellationError { toast("已停止") }
            catch { self.error = error.localizedDescription }
        }
    }
}
