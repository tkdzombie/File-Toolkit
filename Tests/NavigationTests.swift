import AppKit

// Send only to this process. A synthetic window-bound wheel event exercises
// AppKit's real monitor without changing the system cursor or focus.
private final class PreviewWheelEvent: NSEvent {
    weak var target: NSWindow?
    var point = NSPoint.zero
    var flags = NSEvent.ModifierFlags()
    override var type: NSEvent.EventType { .scrollWheel }
    override var timestamp: TimeInterval { ProcessInfo.processInfo.systemUptime }
    override var locationInWindow: NSPoint { point }
    override var window: NSWindow? { target }
    override var windowNumber: Int { target?.windowNumber ?? 0 }
    override var modifierFlags: NSEvent.ModifierFlags { flags }
    override var hasPreciseScrollingDeltas: Bool { false }
    override var scrollingDeltaX: CGFloat { 0 }
    override var scrollingDeltaY: CGFloat { -1 }
    override var phase: NSEvent.Phase { [] }
    override var momentumPhase: NSEvent.Phase { [] }
}

enum NavigationTests {
    @MainActor private static func scrollBounds(_ desk: Desk) throws {
        let app = NSApplication.shared
        let panel = NSPanel(contentRect: CGRect(x: 0, y: 0, width: 352, height: 438),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        let view = PreviewScrollArea.Area(frame: CGRect(x: 16, y: 140, width: 320, height: 188))
        view.desk = desk
        panel.contentView?.addSubview(view)
        defer { view.removeFromSuperview(); panel.close() }
        func scroll(_ x: CGFloat, _ y: CGFloat, _ flags: NSEvent.ModifierFlags = []) {
            let event = PreviewWheelEvent()
            event.target = panel
            event.point = CGPoint(x: x, y: y)
            event.flags = flags
            app.sendEvent(event)
        }
        let initial = desk.index
        scroll(150, 21)
        scroll(150, 378)
        scroll(5, 202)
        scroll(170, 197, .command)
        try expect(desk.index == initial, "在保存区、标题、侧栏或按住修饰键时滚动不能翻页")
        scroll(170, 197)
        try expect(desk.index == initial + 1, "预览内部滚动才翻页")
        view.removeFromSuperview()
        scroll(170, 197)
        try expect(desk.index == initial + 1, "预览移除后立即停止接收滚轮操作")
        desk.select(initial)
    }

    @MainActor static func run() async throws {
        let controller = ToolkitApplication()
        let desk = controller.desk
        let f = try TestFiles()
        defer { desk.cleanup(); f.clean() }
        do {
            let demo = try f.pdf("整页图片.pdf", pages: 2) { context, index in
                context.setFillColor(index == 0 ? NSColor.red.cgColor : NSColor.blue.cgColor)
                context.fill(CGRect(x: 0, y: 0, width: 360, height: 500))
            }
            let board = NSPasteboard.withUniqueName()
            defer { board.releaseGlobally() }
            desk.load([demo], as: .organize)
            try await BatchTests.wait(desk)
            desk.turnPreview(by: 1)
            desk.rotate(desk.pages[1].id)
            desk.zoomBy(2)
            do {
                let app = NSApplication.shared
                let original = app.mainMenu, windows = app.windowsMenu
                let window = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                controller.window = window
                defer {
                    app.mainMenu = original
                    app.windowsMenu = windows
                    window.close()
                    controller.window = nil
                }
                controller.menus()
                let edit = app.mainMenu?.items.compactMap(\.submenu).first { $0.title == "编辑" }
                guard let copy = edit?.item(withTitle: "复制当前页为图片"),
                      copy.keyEquivalent == "c", copy.keyEquivalentModifierMask == [.command, .shift],
                      controller.validateMenuItem(copy) else { throw DeskError("缺少当前预览整页复制快捷键") }
                desk.overview = true
                try expect(!controller.validateMenuItem(copy), "页面总览不应复制隐藏的当前页")
                desk.overview = false
                let tool = desk.tool
                desk.tool = .redact
                try expect(!controller.validateMenuItem(copy), "遮盖时禁用整页复制快捷键")
                desk.tool = tool
            }
            desk.copyPreviewImage(to: board)
            await desk.copyingPage?.value
            guard let data = board.data(forType: .png), let png = NSBitmapImageRep(data: data),
                  let color = png.colorAt(x: 7, y: 7)?.usingColorSpace(.deviceRGB) else {
                throw DeskError("不能复制当前预览图")
            }
            try expect(color.blueComponent > 0.9 && color.redComponent < 0.1 &&
                       png.pixelsWide > png.pixelsHigh && png.pixelsWide >= 1800,
                       "复制旋转后的第二页，不截取缩放窗口或缩略图")
            try expect(desk.index == 1 && desk.zoom == 2 && desk.result == nil &&
                       (try FileManager.default.contentsOfDirectory(atPath: f.root.path)).count == 1,
                       "整页复制保持缩放和页码，不另存")
            desk.copyPreviewImage(to: board)
            board.clearContents()
            board.setString("保留新内容", forType: .string)
            await desk.copyingPage?.value
            try expect(board.string(forType: .string) == "保留新内容", "复制整页不覆盖较新的剪贴板")
            desk.reset()
        }
        let file = try f.pdf("页码.pdf",pages:13)
        desk.load([file],as:.crop)
        try await BatchTests.wait(desk)
        try scrollBounds(desk)
        desk.options.range = "6,3,10,11,12,4,2,8,7"
        let order = desk.options.range
        try expect(desk.jumpTo(" １２ ") && desk.index == 11,"接受全角页码")
        for bad in ["","负一","0","＋4","14","1,2","-1","0x8","2.5",String(repeating:"9",count:512)] {
            try expect(!desk.jumpTo(bad) && desk.index==11,"忽略非法跳页 \(bad.prefix(10))")
        }
        desk.turnPreview(by:1)
        desk.turnPreview(by:1)
        try expect(desk.index==12,"到末页停止")
        desk.zoomBy(1.4)
        try expect(desk.zoom == 1.4 && desk.current?.crop == Sheet.full,"缩放不裁剪")
        desk.zoomBy(99)
        try expect(desk.zoom == 12,"限制最大倍率")
        desk.zoomBy(.nan)
        try expect(desk.zoom == 12,"拒绝无效倍率")
        desk.zoomBy(0.001)
        try expect(desk.zoom==1,"恢复适应尺寸")
        var gesture = PreviewScroll()
        func wheel(_ y: CGFloat, x: CGFloat = 0, precise: Bool = false,
                   phase: NSEvent.Phase = [], momentum: Bool = false, time: TimeInterval = 1) -> Bool {
            gesture.apply(to: desk, x: x, y: y, precise: precise, phase: phase,
                          momentum: momentum, time: time)
        }
        try expect(wheel(1) && desk.index == 11, "整页预览时滚轮向上翻一页")
        try expect(!wheel(1, x:5) && desk.index == 11, "横向滚动不翻页")
        desk.zoomBy(2)
        try expect(!wheel(-1) && desk.index == 11, "放大时让出滚动事件")
        desk.zoomBy(0.5)
        _ = wheel(8, precise:true, phase:.began)
        try expect(desk.index == 11, "手指轻微晃动不翻页")
        _ = wheel(36, precise:true, phase:.changed)
        _ = wheel(42, precise:true, phase:.changed)
        _ = wheel(45, precise:true, phase:.ended)
        _ = wheel(62, precise:true, momentum:true)
        try expect(desk.index == 10, "单次触控板滑动及惯性只翻一页")
        _ = wheel(-52, precise:true, phase:.began)
        try expect(desk.index == 11, "下一次反向滑动立即生效")
        desk.changeTool(.layout)
        desk.options.layout.pattern = .four
        try expect(desk.jumpTo("3") && desk.proofIndex==2 && desk.index == 6,"跳到第三张输出纸")
        try expect(!desk.jumpTo("4") && desk.index==6,"拼版上限不能用原页数")
        desk.turnPreview(by:-1)
        try expect(desk.proofIndex==1 && desk.index==11,"第二张拼版指向原第十二页")
        _ = wheel(-1)
        try expect(desk.proofIndex == 2 && desk.index == 6, "按照拼版输出顺序翻页")
        desk.overview = true
        try expect(!wheel(-1), "总览保留缩略图滚动")
        try expect(desk.jumpTo("1") && desk.index==0 && desk.proofIndex==nil,"总览按源页跳转")
        desk.turnPreview(by:-1)
        try expect(desk.index==0 && desk.options.range==order && desk.history.isEmpty,"跳转不修改导出范围，不生成撤销记录")
        desk.busy = "blocked"
        try expect(!desk.jumpTo("9") && desk.index==0,"任务期间不能跳转")
        desk.busy = nil
        let first = RenderRequest(pages:[desk.pages[0]], pixels:900)
        _ = try first.render()
        let replacement = try f.pdf("新版本.pdf", pages:2)
        try Data(contentsOf:replacement).write(to:file, options:.atomic)
        let stale = try? first.render()
        try expect(stale == nil, "预览中的文档被替换后，不能混用新旧版本的页面")
        desk.reset()
        try expect(!desk.jumpTo("1"),"首页禁用跳转")
        print("OK  jump and zoom, full-width digits, sheet navigation, overview and range preservation")
        let a = try PictureTests.sample(f("凭证.png")).source
        let b = try PictureTests.sample(f("附件.png")).source
        desk.load([a,b], as:.photo)
        try await BatchTests.wait(desk)
        try expect(desk.pages.count == 2, "两张凭证都可预览")
        let frames = desk.pages.map { RenderRequest(pages:[$0], pixels:900) }
        for request in frames { _ = try await desk.previews.frame(request) }
        let started = ContinuousClock.now
        for i in 0..<8 { _ = try await desk.previews.frame(frames[i % 2]) }
        let elapsed = started.duration(to: .now)
        print("Repeated preview of two pictures, eight turns:", elapsed)
        try expect(elapsed < .milliseconds(450), "反复查看最近两张凭证不应每次都等待参数防抖")
        var rotated = desk.pages[0]
        rotated.turns = 1
        let portrait = try await desk.previews.frame(RenderRequest(pages:[rotated], pixels:900)).0
        try expect(portrait.size.height > portrait.size.width, "旋转后显示新的画面")
        try Data(contentsOf:a).write(to:b, options:.atomic)
        let outdated = try? await desk.previews.frame(frames[1])
        try expect(outdated == nil, "原件被替换时不能显示之前的画面")
    }
}
