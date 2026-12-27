import AppKit

// ./test.sh crop
struct CropTests {
    static func check(_ value: CGRect, _ expected: CGRect) {
        let difference = max(abs(value.minX - expected.minX), abs(value.minY - expected.minY),
                             abs(value.width - expected.width), abs(value.height - expected.height))
        precondition(difference < 0.000001, "Expected \(expected) but got \(value)")
    }

    @MainActor static func main() {
        let portrait = CGSize(width: 800, height: 1000)
        let bounds = CGRect(x: 0, y: 0, width: 524, height: 524)
        let whole = CropGeometry(size: portrait, in: bounds, crop: CropGeometry.full)!
        check(whole.page, CGRect(x: 62, y: 12, width: 400, height: 500))
        precondition(CropGeometry(size: .zero, in: bounds, crop: .zero) == nil)
        precondition(CropGeometry(size: portrait, in: .zero, crop: .zero) == nil)
        let first = CGPoint(x: 102, y: 112), last = CGPoint(x: 302, y: 312)
        let saved = CGRect(x: 0.10, y: 0.20, width: 0.50, height: 0.40)
        precondition(whole.hit(first) == .draw && whole.hit(.zero) == nil)
        check(whole.dragged(.draw, from: first, to: last), saved)
        check(whole.dragged(.draw, from: last, to: first), saved)
        let layout = CropGeometry(size: portrait, in: bounds, crop: saved)!
        check(layout.selection, CGRect(x: 102, y: 112, width: 200, height: 200))
        let center = CGPoint(x: 202, y: 212)
        precondition(layout.hit(center) == .move)
        precondition(layout.hit(center, redraw: true) == .draw)
        precondition(layout.hit(first) == .edge(x: -1, y: -1))
        precondition(layout.hit(last) == .edge(x: 1, y: 1))
        precondition(layout.hit(CGPoint(x: 100, y: 212)) == .edge(x: -1, y: 0))
        precondition(layout.hit(CGPoint(x: 202, y: 314)) == .edge(x: 0, y: 1))
        check(layout.dragged(.move, from: center, to: .zero), CGRect(x: 0, y: 0, width: 0.5, height: 0.4))
        let far = CGPoint(x: 2000, y: 2000)
        check(layout.dragged(.move, from: center, to: far), CGRect(x: 0.5, y: 0.6, width: 0.5, height: 0.4))
        check(layout.dragged(.edge(x: -1, y: -1), from: first, to: .zero),
              CGRect(x: 0, y: 0, width: 0.6, height: 0.6))
        check(layout.dragged(.edge(x: 1, y: 0), from: last, to: far),
              CGRect(x: 0.10, y: 0.20, width: 0.90, height: 0.40))
        check(layout.dragged(.edge(x: 0, y: 1), from: last, to: center),
              CGRect(x: 0.10, y: 0.20, width: 0.50, height: 0.20))

        // Dragging past the other side or off the page should never produce an invalid crop.
        let wide = CropGeometry(size: CGSize(width: 1000, height: 10), in: bounds, crop: saved)!
        for geometry in [whole, layout, wide] {
            for x in -1...1 {
                for y in -1...1 {
                    for part: CropGeometry.Part in [.draw, .move, .edge(x: x, y: y)] {
                        for start in [first, center, last, far] {
                            for end in [.zero, first, center, last, far] {
                                let result = geometry.dragged(part, from: start, to: end)
                                precondition(result.width > 0 && result.height > 0)
                                precondition(result.minX >= 0 && result.minY >= 0)
                                precondition(result.maxX < 1.000001 && result.maxY < 1.000001)
                            }
                        }
                    }
                }
            }
        }
        print("Crop geometry checks passed.")
    }
}
