import PDFKit

/// Turn normalized user selections into PDF default user-space points after
/// page assembly, including the effective CropBox, rotation and photo margins.
struct ReviewPlan {
    private var records = Data()
    private(set) var count = 0

    mutating func collect(_ sheet:Sheet, page:PDFPage, index:Int, bounds:CGRect) throws {
        let matrix = page.transform(for:.cropBox)
        let origin = page.bounds(for:.cropBox).applying(matrix).origin
        let inverse = matrix.inverted()
        for item in sheet.notes {
            guard let subtype = item.kind.subtype else { continue }
            try Task.checkCancellation()
            let regions = item.regions.map { $0.intersection(sheet.crop) }.filter { !$0.isEmpty }
            guard !regions.isEmpty else { continue }
            let complete = item.regions.allSatisfy { sheet.crop.insetBy(dx:-1e-9,dy:-1e-9).contains($0) }
            let message = complete ? item.comment : ""
            guard message.utf8.count <= 16_384, !message.contains("\0"), regions.count <= 32_768, count<500_000,
                  let c = item.color.value.usingColorSpace(.sRGB) else { throw DeskError("批注过长或格式异常。") }
            let header = "\(index) \(subtype) \(item.id.uuidString) \(c.redComponent) \(c.greenComponent) \(c.blueComponent) \(regions.count) \(message.utf8.count)\n"
            records.append(contentsOf:header.utf8)
            records.append(contentsOf:message.utf8)
            records.append(10)
            for box in regions {
                let rect = item.displayBox(bounds,crop:sheet.crop,region:box).offsetBy(dx:origin.x,dy:origin.y)
                let corners = [CGPoint(x:rect.minX,y:rect.maxY),CGPoint(x:rect.maxX,y:rect.maxY),
                               CGPoint(x:rect.maxX,y:rect.minY),CGPoint(x:rect.minX,y:rect.minY)]
                for i in [0,1,3,2] {
                    let pt = corners[(i+item.turns)&3].applying(inverse)
                    guard pt.x.isFinite, pt.y.isFinite else { throw DeskError("无法定位第 \(index+1) 页的批注。") }
                    records.append(contentsOf:"\(pt.x) \(pt.y) ".utf8)
                }
                records.append(10)
            }
            count += 1
        }
    }
    func write(_ source:URL, to url:URL, in scratch:Scratch) throws {
        guard count>0 else { return try FileManager.default.copyItem(at:source,to:url) }
        let plan=scratch.url("review.txt")
        var data = Data("\(count)\n".utf8)
        data.append(records)
        try data.write(to:plan,options:.withoutOverwriting)
        try LocalPDF.run(["review",source.path,plan.path,url.path],helper:.composer,strict:true)
    }
}
