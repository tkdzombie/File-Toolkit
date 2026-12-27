import AppKit
import PDFKit

enum LayoutPattern: String, CaseIterable, Codable {
    case fit = "单页缩放", two = "2 合 1", four = "4 合 1", six = "6 合 1", nine = "9 合 1", booklet = "小册子"
    var grid: (x: Int, y: Int) {
        switch self {
        case .fit: return (1,1)
        case .two, .booklet: return (2,1)
        case .four: return (2,2)
        case .six: return (3,2)
        case .nine: return (3,3)
        }
    }
}

enum LayoutPaper: String, CaseIterable, Codable {
    case a4 = "A4", a3 = "A3", letter = "Letter"
    var size: CGSize {
        switch self {
        case .a4: return CGSize(width: 210 * 72 / 25.4, height: 297 * 72 / 25.4)
        case .a3: return CGSize(width: 297 * 72 / 25.4, height: 420 * 72 / 25.4)
        case .letter: return CGSize(width: 612, height: 792)
        }
    }
}

struct LayoutOptions: Equatable, Codable {
    var pattern: LayoutPattern = .two
    var paper: LayoutPaper = .a4
    var margin: CGFloat = 18
    var gap: CGFloat = 10
    var border = false
    var rightToLeft = false

    /// Each row returned here is a physical side, in top-left reading order.
    func plan(_ count: Int) -> [[Int?]] {
        guard count > 0 else { return [] }
        let cols = pattern.grid.x, rows = pattern.grid.y
        var result = [[Int?]]()
        if pattern == .booklet {
            let padded = (count + 3) / 4 * 4
            for leaf in 0..<(padded / 4) {
                let top = 2 * leaf, bottom = padded - 1 - top
                for pair in [[bottom, top], [top+1, bottom-1]] {
                    let order = rightToLeft ? Array(pair.reversed()) : pair
                    result.append(order.map { $0 < count ? $0 : nil })
                }
            }
        } else {
            for base in stride(from: 0, to: count, by: cols * rows) {
                let indices: [Int?] = (0..<(cols*rows)).map { base + $0 < count ? base + $0 : nil }
                result.append(indices)
            }
        }
        return result
    }

    func write(_ pages: [Sheet], to url: URL, only side: Int? = nil,visibleOnly:Bool = false) throws {
        let scratch = try Scratch()
        defer { scratch.clean() }
        let source = scratch.url("source.pdf")
        var plan = plan(pages.count)
        var selection = pages
        if let side {
            guard plan.indices.contains(side) else { throw DeskError("没有可预览的排版页。") }
            selection = []
            let indices: [Int?] = plan[side].map { id in
                guard let id else { return nil }
                selection.append(pages[id])
                return selection.count - 1
            }
            if selection.isEmpty { selection = Array(pages.prefix(1)) }
            plan = [indices]
        }
        try PDFEngine.export(selection, to: source, paper: .original, margin: 0, join: .separate, gap: 0,
                             visibleOnly:visibleOnly)
        guard let document = PDFDocument(url: source) else { throw DeskError("无法读取排版页面。") }
        var sides = [PhysicalSide]()
        let grid = pattern.grid
        let outer = min(max(margin, 0), 72), inner = min(max(gap, 0), 72)
        for indices in plan {
            try Task.checkCancellation()
            var size = paper.size
            var landscape = grid.x > grid.y
            if pattern == .fit, let id = indices[0] {
                let native = try PDFEngine.dimensions(selection[id])
                landscape = native.width > native.height
            }
            if landscape { size = CGSize(width: size.height, height: size.width) }
            var layout = PhysicalSide(size: size)
            let w = (size.width - 2*outer - CGFloat(grid.x - 1) * inner) / CGFloat(grid.x)
            let h = (size.height - 2*outer - CGFloat(grid.y - 1) * inner) / CGFloat(grid.y)
            for (slot, id) in indices.enumerated() {
                guard let id else { continue }
                try Task.checkCancellation()
                try autoreleasepool {
                    let x = outer + CGFloat(slot % grid.x) * (w + inner)
                    let y = size.height - outer - h - CGFloat(slot / grid.x) * (h + inner)
                    let frame = CGRect(x: x, y: y, width: w, height: h)
                    guard let page = document.page(at: id) else { throw DeskError("排版缺少页面。") }
                    let dim = PDFEngine.visibleSize(page)
                    let scale = min(w / dim.width, h / dim.height)
                    guard scale.isFinite && scale > 0 else { throw DeskError("排版比例无效。") }
                    let visible = CGRect(x: frame.midX - dim.width * scale / 2, y: frame.midY - dim.height * scale / 2,
                                         width: dim.width * scale, height: dim.height * scale)
                    layout.add(id, at: visible, border: border)
                }
            }
            sides.append(layout)
        }
        try PhysicalSide.write(sides, from: source, to: url)
    }
}

struct PhysicalSide {
    let size: CGSize
    private var cells: [String] = []
    init(size: CGSize) { self.size = size }
    mutating func add(_ index: Int, at box: CGRect, border: Bool = false) {
        cells.append("\(index) \(box.minX) \(box.minY) \(box.width) \(box.height) \(border ? 1 : 0)")
    }
    static func write(_ sides: [Self], from source: URL, to output: URL) throws {
        guard !sides.isEmpty else { throw DeskError("缺少可供排版的页面。") }
        let scratch = try Scratch()
        defer { scratch.clean() }
        let plan = scratch.url("plan.txt")
        var rows = [String(sides.count)]
        for side in sides {
            rows.append("\(side.size.width) \(side.size.height) \(side.cells.count)")
            rows.append(contentsOf: side.cells)
        }
        try (rows.joined(separator: "\n") + "\n").write(to: plan, atomically: true, encoding: .utf8)
        try LocalPDF.run([source.path, plan.path, output.path], helper:.composer)
    }
}

struct SliceOptions: Equatable, Codable {
    var columns = 2
    var rows = 1
    var cutX: CGFloat = 0.5
    var cutY: CGFloat = 0.5
    var reverse = false
    var valid: Bool { (1...6).contains(rows) && (1...6).contains(columns) && rows * columns > 1 }
    var xCuts: [CGFloat] { Self.cuts(count: columns, offset: cutX) }
    var yCuts: [CGFloat] { Self.cuts(count: rows, offset: cutY) }
    static func cuts(count: Int, offset: CGFloat) -> [CGFloat] {
        if count == 2 { return [0, min(0.95, max(0.05, offset)), 1] }
        let n = max(1, min(count, 6))
        return (0...n).map { CGFloat($0) / CGFloat(n) }
    }
    var frames: [CGRect] {
        var rects = [CGRect]()
        let x = xCuts, y = yCuts
        for r in y.indices.dropLast() {
            for i in x.indices.dropLast() {
                let c = reverse ? x.count - i - 2 : i
                rects.append(CGRect(x: x[c], y: y[r], width: x[c+1]-x[c], height: y[r+1]-y[r]))
            }
        }
        return rects
    }
    func divide(_ originals: [Sheet]) throws -> [Sheet] {
        guard valid else { throw DeskError("请选择至少两格。") }
        let parts = frames
        var results = [Sheet]()
        for original in originals {
            try Task.checkCancellation()
            let region = original.crop
            for part in parts {
                var slice = original.duplicate()
                slice.crop = CGRect(x: region.minX + region.width * part.minX, y: region.minY + region.height * part.minY,
                                    width: region.width * part.width, height: region.height * part.height)
                results.append(slice)
            }
        }
        return results
    }
}
