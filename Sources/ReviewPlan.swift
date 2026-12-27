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
            let regions = item.regions.filter { !$0.intersection(sheet.crop).isEmpty }
            guard !regions.isEmpty else { continue }
            let complete = item.regions.allSatisfy { sheet.crop.insetBy(dx:-1e-9,dy:-1e-9).contains($0) }
            let message = complete ? item.comment : ""
            guard message.utf8.count <= 16_384, !message.contains("\0"), regions.count <= 32_768, count<500_000,
                  let c = item.color.value.usingColorSpace(.sRGB) else { throw DeskError("批注过长或格式异常。") }
            let header = "\(index) \(subtype) \(item.id.uuidString) \(c.redComponent) \(c.greenComponent) \(c.blueComponent) \(regions.count) \(message.utf8.count)\n"
            records.append(contentsOf:header.utf8)
            records.append(contentsOf:message.utf8)
            records.append(10)
            for original in regions {
                let box = original.intersection(sheet.crop)
                let rect = item.displayBox(bounds,crop:sheet.crop,region:box).offsetBy(dx:origin.x,dy:origin.y)
                let corners = [CGPoint(x:rect.minX,y:rect.maxY),CGPoint(x:rect.maxX,y:rect.maxY),
                               CGPoint(x:rect.maxX,y:rect.minY),CGPoint(x:rect.minX,y:rect.minY)]
                for i in [0,1,3,2] {
                    let pt = corners[(i+item.turns)&3].applying(inverse)
                    guard pt.x.isFinite, pt.y.isFinite else { throw DeskError("无法定位第 \(index+1) 页的批注。") }
                    records.append(contentsOf:"\(pt.x) \(pt.y) ".utf8)
                }
                records.append(10)
                if item.kind != .highlight {
                    let full = item.displayBox(bounds,crop:sheet.crop,region:original).offsetBy(dx:origin.x,dy:origin.y)
                    let weight = min(bounds.width/sheet.crop.width,bounds.height/sheet.crop.height)*item.width
                    let line = item.markupLine(in:full,weight:weight)
                    records.append(contentsOf:"\(line.width) \(line.points.count) ".utf8)
                    for pt in line.points {
                        let p = pt.applying(inverse)
                        records.append(contentsOf:"\(p.x) \(p.y) ".utf8)
                    }
                    records.append(10)
                }
                guard records.count<64*1024*1024 else { throw DeskError("批注过多，请分段导出。") }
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

extension PageNote {
    /// Use the same polyline in the live overlay and in the PDF appearance.
    /// Compute in the original text direction, then rotate with the sheet.
    func markupLine(in rect:CGRect,weight:CGFloat) -> (width:CGFloat,points:[CGPoint]) {
        let w = turns.isMultiple(of:2) ? rect.width : rect.height
        let h = turns.isMultiple(of:2) ? rect.height : rect.width
        guard w.isFinite, h.isFinite, min(w,h)>0 else { return (0,[]) }
        let lineWidth = min(weight,h*(kind == .wave ? 0.055 : 0.075),w*0.20)
        let steps = kind == .wave ? 2*Int(max(1,min(2048,(w/h*3.0).rounded()))) : 1
        var path=[CGPoint]()
        for i in 0...steps {
            let x = lineWidth*0.5 + CGFloat(i)/CGFloat(steps)*(w-lineWidth)
            let y:CGFloat
            if kind == .strike { y=h*0.50 }
            else if kind == .wave { y=h*(i.isMultiple(of:2) ? 0.065 : 0.152) }
            else { y=h*0.11 }
            let point:CGPoint
            switch turns & 3 {
            case 1: point = CGPoint(x:rect.minX+y,y:rect.maxY-x)
            case 2: point = CGPoint(x:rect.maxX-x,y:rect.maxY-y)
            case 3: point = CGPoint(x:rect.maxX-y,y:rect.minY+x)
            default: point = CGPoint(x:rect.minX+x,y:rect.minY+y)
            }
            path.append(point)
        }
        return (lineWidth,path)
    }
}
