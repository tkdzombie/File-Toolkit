import AppKit
import PDFKit
@MainActor final class WheelTestDrag: NSObject, NSDraggingInfo {
    var draggingDestinationWindow: NSWindow?
    var draggingSourceOperationMask: NSDragOperation = .copy
    var draggingLocation = CGPoint(x: 164, y: 164)
    nonisolated var draggedImage: NSImage? { nil }
    var draggedImageLocation: NSPoint { draggingLocation }
    var draggingPasteboard = NSPasteboard.withUniqueName()
    var draggingSource: Any? { nil }
    var draggingSequenceNumber = 1
    var draggingFormation: NSDraggingFormation = .none
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 0
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    func resetSpringLoading() {}
    func slideDraggedImage(to screenPoint: NSPoint) {}
    func enumerateDraggingItems(options: NSDraggingItemEnumerationOptions = [], for view: NSView?,
                                classes: [AnyClass], searchOptions: [NSPasteboard.ReadingOptionKey: Any] = [:],
                                using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
}

@MainActor enum WheelTests {
    static func run() async throws {
        let center = CGPoint(x: 164, y: 164)
        let top = CGPoint(x: 164, y: 274)
        var pause = WheelGesture(at: center, time: 0)
        try expect(!pause.trigger(at: center, time: 1, mode: .pause, option: true), "静止按住不接管点击")
        try expect(pause.trigger(at: top, time: 1.2, mode: .pause, option: false), "长按后拖动")
        try expect(!pause.trigger(at: top, time: 2, mode: .pause, option: true), "同一次拖动仅触发一次")
        var drag = WheelGesture(at: center, time: 0)
        try expect(!drag.trigger(at: top, time: 0.1, mode: .pause, option: false), "普通拖动")
        try expect(!drag.trigger(at: top, time: 0.5, mode: .pause, option: false), "短暂停顿")
        try expect(drag.trigger(at: top, time: 0.6, mode: .pause, option: false), "拖后停顿")
        var key = WheelGesture(at: center, time: 0)
        try expect(!key.trigger(at: top, time: 0.1, mode: .off, option: true), "关闭")
        try expect(!key.trigger(at: top, time: 1, mode: .option, option: false), "仅快捷键")
        try expect(key.trigger(at: top, time: 1.1, mode: .option, option: true), "按键即时触发")
        let screen = CGRect(x: -1600, y: 32, width: 1600, height: 940)
        for x in [screen.minX, screen.maxX] {
            for y in [screen.minY, screen.maxY] {
                try expect(screen.contains(WheelLayout.frame(at: CGPoint(x: x, y: y), in: screen)), "多屏四角")
            }
        }
        for n in 4...8 {
            for i in 0..<n {
                let angle = 2 * CGFloat.pi * CGFloat(i) / CGFloat(n)
                let point = CGPoint(x: 164 + sin(angle) * 115, y: 164 + cos(angle) * 115)
                try expect(WheelLayout.index(at: point, count: n) == i, "方向与按钮一致")
            }
        }
        try expect(WheelLayout.index(at: center, count: 8) == nil && WheelLayout.index(at: .zero, count: 8) == nil,
                   "中心及盘外不执行")
        let f = try TestFiles()
        defer { f.clean() }
        let a = try f.pdf("第一 份.pdf")
        let b = try f.pdf("第二%.PDF", pages: 2)
        let before = try Data(contentsOf: a)
        try expect(WheelLayout.options(for: [a]).first == .docx && WheelLayout.options(for: [a,b]).first == .organize, "单份和多份")
        try expect(WheelLayout.options(for: [f("1.JPG"), f("2.heic")]).first == .photo, "图片")
        try expect(WheelLayout.options(for: [f("1.docx")]).first == .word, "文档")
        try expect(WheelLayout.options(for: [f("1.xlsx")]).contains(.sheetRows), "工作表")
        try expect(!WheelLayout.options(for: [f("1.docx"), f("1.xlsx")]).contains(.officeAssembly), "异类文档")
        for urls in [[], [f.root], [f("x.zip"),a], [URL(string: "https://example.org/x.pdf")!],
                     [URL(string:"file://example.org/file.pdf")!]] {
            try expect(WheelLayout.options(for: urls).isEmpty, "忽略非本地或不支持的拖放")
        }
        let desk = Desk()
        defer { desk.cleanup() }
        let dragInfo = WheelTestDrag()
        defer { dragInfo.draggingPasteboard.releaseGlobally() }
        var presented = 0
        let wheel = WheelDropView(desk: desk, onAccepted: { presented += 1 }, dismiss: {})
        wheel.configure([a], at: CGPoint(x: 50, y: 164))
        wheel.updateSelection(CGPoint(x: 52, y: 164))
        try expect(wheel.selected == nil, "贴边弹出不能预选工具")
        wheel.updateSelection(center)
        try expect(wheel.selected == nil, "从边缘拖回圆心取消")
        dragInfo.draggingSourceOperationMask = .move
        try expect(wheel.draggingEntered(dragInfo).isEmpty && !wheel.performDragOperation(dragInfo), "拒绝移动原件")
        dragInfo.draggingSourceOperationMask = .copy
        try expect(dragInfo.draggingPasteboard.writeObjects([b as NSURL, a as NSURL]), "写入隔离拖放板")
        try expect(wheel.draggingEntered(dragInfo).isEmpty && wheel.files == [b,a], "保序接收，中心不执行")
        try expect(!wheel.prepareForDragOperation(dragInfo), "中心取消")
        dragInfo.draggingLocation = top
        try expect(wheel.draggingUpdated(dragInfo) == .copy && wheel.selected == 0, "向上")
        dragInfo.draggingLocation = center
        try expect(!wheel.performDragOperation(dragInfo) && desk.busy == nil && presented == 0, "移回中心无操作")
        dragInfo.draggingLocation = top
        try expect(wheel.performDragOperation(dragInfo) && !wheel.performDragOperation(dragInfo) && presented == 1, "仅执行一次")
        try await BatchTests.wait(desk)
        try expect(desk.quickResult && desk.result.flatMap { PDFDocument(url: $0)?.pageCount } == 3, desk.error ?? "合并结果")
        try expect(desk.pages.first?.source == b && desk.pages.last?.source == a, "按拖入次序合并")
        try expect(try Data(contentsOf: a) == before, "原件不变")
        try expect(desk.receiveWheel([a], tool: .crop), "可继续裁剪")
        try await BatchTests.wait(desk)
        try expect(desk.tool == .crop && !desk.home && desk.result == nil, "裁剪进入预览")
        try expect(!desk.receiveWheel([b], tool: .split) && desk.pages.count == 1, "保护编辑现场")
        desk.reset()
        dragInfo.draggingLocation = center
        _ = wheel.draggingEntered(dragInfo)
        dragInfo.draggingLocation = top
        dragInfo.draggingPasteboard.clearContents()
        dragInfo.draggingPasteboard.writeObjects([a as NSURL])
        try expect(!wheel.performDragOperation(dragInfo) && desk.busy == nil, "来源切换后取消")
        let automatic = desk.automatic
        defer { desk.automatic = automatic }
        desk.automatic = false
        try expect(desk.receiveWheel([b, a], tool: .organize), "手动预览")
        try await BatchTests.wait(desk)
        try expect(!desk.home && desk.result == nil && desk.pages.count == 3, "关闭拖入即导出后等待用户确认")
        print("OK  Finder wheel gestures, geometry, types, isolated drag pasteboard, cancel, merge, crop and edit guard")
    }
}
