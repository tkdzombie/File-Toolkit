import Foundation
import CoreGraphics

/// Vision supplies the table geometry. For ordinary PDFs, a text object is
/// eligible only if it is wholly in a single cell and leaves visible ink there.
struct TableText {
    struct Cell {
        let row:Int
        let column:Int
        let box:CGRect
    }
    private typealias Item = EditableContent.Item
    private let layer:EditableContent
    private let bands:[Int:[Item]]
    private static func band(_ y:CGFloat) -> Int { Int(256 * min(1,max(0,y))) }

    init?(_ page:Sheet) throws {
        guard !page.isPicture, page.notes.isEmpty else { return nil }
        let layer = try EditableContent(page)
        let labels = layer.items.filter {
            guard let text = $0.text, !text.isEmpty, text.count <= 96,
                  !text.contains("\u{fffd}"), !text.contains(where:{ $0.isNewline || $0 == "\t" }),
                  $0.rgba.count == 4, $0.rgba[3] >= 220 else { return false }
            return true
        }
        guard !labels.isEmpty else { return nil }
        self.layer = layer
        self.bands = Dictionary(grouping:labels) { Self.band($0.box.midY) }
    }

    private func candidate(_ frame:CGRect) -> Item? {
        guard frame.width > 0, frame.height > 0, frame.minY.isFinite, frame.maxY.isFinite else { return nil }
        var found:Item?
        for band in Self.band(frame.minY)...Self.band(frame.maxY) {
            for item in bands[band] ?? [] {
                let a = item.box
                guard frame.contains(CGPoint(x:a.midX,y:a.midY)) else { continue }
                let overlap = a.intersection(frame)
                guard found == nil, overlap.width >= 0.96*a.width, overlap.height >= 0.87*a.height else { return nil }
                found = item
            }
        }
        return found
    }

    func reconcile(_ source:[[String]],in cells:[Cell]) throws -> [[String]] {
        guard cells.count <= 50_000 else { return source }
        var pairs = [(Cell,Item)]()
        var used = Set<Int>(), duplicates = Set<Int>()
        for (i,cell) in cells.enumerated() {
            if i % 128 == 0 { try Task.checkCancellation() }
            guard let item = candidate(cell.box), let text = item.text else { continue }
            if !used.insert(item.id).inserted { duplicates.insert(item.id); continue }
            let prior = source[cell.row][cell.column]
            guard prior != text else { continue }
            // A cell with a line wrap or a large discrepancy may have other
            // scanned content in addition to the native text. Keep Vision's result.
            guard prior.isEmpty || abs(prior.count-text.count) <= max(1,prior.count/4) else { continue }
            pairs.append((cell,item))
        }
        pairs.removeAll { duplicates.contains($0.1.id) }
        guard !pairs.isEmpty else { return source }
        // Limit isolated writes and prefer missing values on a very dense page.
        var remaining = 512
        pairs = (pairs.filter { source[$0.0.row][$0.0.column].isEmpty } +
                 pairs.filter { !source[$0.0.row][$0.0.column].isEmpty }).filter { pair in
            guard pair.1.indices.count <= remaining else { return false }
            remaining -= pair.1.indices.count
            return true
        }
        let (a,b) = try layer.proofOmitting(pairs.map { $0.1 })
        guard a.width == b.width, a.height == b.height, a.bitsPerPixel == 32, b.bitsPerPixel == 32,
              let original = a.dataProvider?.data, let proof = b.dataProvider?.data,
              let p = CFDataGetBytePtr(original), let q = CFDataGetBytePtr(proof) else { return source }
        defer { withExtendedLifetime((original,proof)) {} }
        var result = source
        for (cell,item) in pairs {
            try Task.checkCancellation()
            guard let text = item.text else { continue }
            let box = item.box.applying(CGAffineTransform(scaleX:CGFloat(a.width),y:CGFloat(a.height))).integral
            let left = max(0,Int(box.minX)), right = min(a.width,Int(box.maxX))
            let top = max(0,Int(box.minY)), bottom = min(a.height,Int(box.maxY))
            let width = right-left, height = bottom-top
            guard width >= 3, height >= 3 else { continue }
            let vertical = height > width && text.count > 1
            let span = vertical ? height:width
            var ink = [Int](repeating:0,count:text.count)
            for y in top..<bottom {
                let row = p.advanced(by:y*a.bytesPerRow), blank = q.advanced(by:y*b.bytesPerRow)
                for x in left..<right {
                    let i = x*4
                    let distance = max(abs(Int(row[i])-Int(blank[i])),abs(Int(row[i+1])-Int(blank[i+1])),
                                       abs(Int(row[i+2])-Int(blank[i+2])))
                    if distance > 32 { ink[(vertical ? y-top:x-left)*ink.count/span] += 1 }
                }
            }
            let minimum = max(2,width*height/(ink.count*65))
            if ink.allSatisfy({ $0 >= minimum }) { result[cell.row][cell.column] = text }
        }
        return result
    }
}
