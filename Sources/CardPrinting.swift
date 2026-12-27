import AppKit
import PDFKit

enum PhotoTemplate: String, CaseIterable, Codable {
    case card = "卡片正反面", inch = "一寸", twoInch = "二寸", small = "小一寸", passport = "33 × 48", visa = "35 × 45"
    var millimeters: CGSize {
        switch self {
        case .card: return CGSize(width:85.6,height:53.98)
        case .inch: return CGSize(width:25,height:35)
        case .twoInch: return CGSize(width:35,height:49)
        case .small: return CGSize(width:22,height:32)
        case .passport: return CGSize(width:33,height:48)
        case .visa: return CGSize(width:35,height:45)
        }
    }
}
enum PrintStock: String, CaseIterable, Codable { case a4 = "A4", fourBySix = "六寸相纸" }

struct CardOptions: Equatable, Codable {
    var template = PhotoTemplate.card
    var stock = PrintStock.a4
    var copies = 8
    var marks = true
    var replaceBackground: Background?
    var straighten = false
    private static let mm: CGFloat = 72/25.4
    var paper: CGSize {
        template == .card || stock == .a4 ? CGSize(width:210*Self.mm,height:297*Self.mm) : CGSize(width:432,height:288)
    }
    private var itemSize: CGSize {
        let mm = template.millimeters
        return CGSize(width:mm.width*Self.mm,height:mm.height*Self.mm)
    }
    struct Slot { let index: Int; let box: CGRect }
    func layout(_ count: Int) -> [[Slot]] {
        guard count > 0 else { return [] }
        let unit = Self.mm, area = paper, cell = itemSize
        let margin = (stock == .a4 ? 8.0 : 3.0)*unit
        let gap = (template == .card ? 24.0 : 3.0)*unit
        let cols = template == .card ? 1 : max(1,Int((area.width - 2*margin + gap)/(cell.width + gap)))
        let rows = template == .card ? 2 : max(1,Int((area.height - 2*margin + gap)/(cell.height + gap)))
        let repeats = template == .card ? 1 : max(1,min(copies,60))
        let total = count*repeats
        var sheets = [[Slot]]()
        for start in stride(from:0,to:total,by:cols*rows) {
            let items = min(total - start,cols*rows)
            let usedCols = min(items, cols), usedRows = (items+cols-1)/cols
            let x0 = (area.width - cell.width * CGFloat(usedCols) - CGFloat(usedCols-1)*gap)/2
            let y0 = (area.height + cell.height * CGFloat(usedRows) + CGFloat(usedRows-1)*gap)/2
            var side = [Slot]()
            for slot in 0..<items {
                let x = x0 + CGFloat(slot%cols)*(cell.width+gap)
                let y = y0 - CGFloat(slot/cols)*(cell.height+gap) - cell.height
                side.append(Slot(index:(start+slot)/repeats,box:CGRect(x:x,y:y,width:cell.width,height:cell.height)))
            }
            sheets.append(side)
        }
        return sheets
    }

    private func original(_ sheet: Sheet) throws -> CGImage {
        let resolution = Int((max(itemSize.width,itemSize.height)*600/72).rounded(.up))
        if template == .card && straighten {
            return try ScanEngine.image(sheet,options:ScanOptions(style:.original),maxPixels:resolution)
        }
        if template != .card, let bg = replaceBackground {
            return try CutoutEngine.image(sheet,options:CutoutOptions(background:bg),maxPixels:resolution)
        }
        let size = try PhotoOptions(width:resolution).size(for:sheet)
        return try PDFEngine.raster(sheet,size:size,fill:false,alpha:false)
    }
    func write(_ pages:[Sheet], to target:URL, only index:Int? = nil) throws {
        let sides = layout(pages.count)
        var area = CGRect(origin:.zero,size:paper)
        guard !sides.isEmpty, index.map({sides.indices.contains($0)}) ?? true,
              let ctx = CGContext(target as CFURL,mediaBox:&area,nil) else { throw DeskError("无法创建排版页面。") }
        defer { ctx.closePDF() }
        ctx.interpolationQuality = .high
        var previous: (Int,CGImage)?
        for (i,side) in sides.enumerated() where index == nil || i == index {
            ctx.beginPDFPage(nil)
            ctx.setFillColor(CGColor(gray:1,alpha:1)); ctx.fill(area)
            for item in side {
                try Task.checkCancellation()
                if previous?.0 != item.index { previous = (item.index,try autoreleasepool { try original(pages[item.index]) }) }
                guard let image = previous?.1 else { throw DeskError("图片无法读取。") }
                let box = item.box
                let sx = box.width/CGFloat(image.width), sy = box.height/CGFloat(image.height)
                let scale = template == .card ? min(sx,sy) : max(sx,sy)
                let w = CGFloat(image.width)*scale, h = CGFloat(image.height)*scale
                ctx.saveGState()
                ctx.clip(to:box)
                ctx.draw(image,in:CGRect(x:box.midX-w/2,y:box.midY-h/2,width:w,height:h))
                ctx.restoreGState()
                if marks { cropMarks(box,in:ctx) }
            }
            ctx.endPDFPage()
        }
    }

    private func cropMarks(_ box:CGRect,in ctx:CGContext) {
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.setLineWidth(0.35)
        ctx.setStrokeColor(gray:0.44,alpha:1)
        for x in [box.minX,box.maxX] {
            for y in [box.minY,box.maxY] {
                let dx:CGFloat = x == box.minX ? -1:1
                let dy:CGFloat = y == box.minY ? -1:1
                ctx.move(to:CGPoint(x:x+dx*0.8,y:y));ctx.addLine(to:CGPoint(x:x+dx*3.8,y:y))
                ctx.move(to:CGPoint(x:x,y:y+dy*0.8));ctx.addLine(to:CGPoint(x:x,y:y+dy*3.8))
            }
        }
        ctx.strokePath()
    }
}
