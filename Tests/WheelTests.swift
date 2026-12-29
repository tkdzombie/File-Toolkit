import AppKit
import PDFKit
import SwiftUI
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
    // Use the actual text control without making another application's
    // window resign key or touching the shared pasteboard.
    private static func rename(_ title: String, owner: Desk, card: WheelPreview) throws {
        _ = NSApplication.shared
        let panel = NSPanel(contentRect: CGRect(origin: .zero, size: WheelCard.size),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        defer { panel.contentView = nil; panel.close() }
        let content = NSHostingView(rootView: WheelCard(owner: owner, work: card.work, preview: card,
            close: {}, edit: {}, chooseFolder: {}, saveAs: {}))
        panel.contentView = content
        content.layoutSubtreeIfNeeded()
        func editable(_ view: NSView) -> NSTextField? {
            if let field = view as? NSTextField, field.isEditable, !field.isHiddenOrHasHiddenAncestor { return field }
            for child in view.subviews {
                if let field = editable(child) { return field }
            }
            return nil
        }
        guard let input = editable(content), input.bounds.width > 75 else {
            throw DeskError("需能在菜单栏直接改名")
        }
        var documentUpdates = 0
        let observation = card.work.objectWillChange.sink { documentUpdates += 1 }
        defer { observation.cancel() }
        for value in ["周", "周例", "周例会", title] {
            input.stringValue = value
            NotificationCenter.default.post(name: NSControl.textDidChangeNotification, object: input)
        }
        try expect(documentUpdates == 0, "连续键入名称不应刷新整个文档预览，触发 \(documentUpdates) 次")
    }

    static func run() async throws {
        let center = CGPoint(x: 164, y: 164)
        let top = CGPoint(x: 164, y: 274)
        let lift = CGPoint(x: 176, y: 168)
        func hold() throws -> WheelGesture {
            var gesture = WheelGesture(at: center, time: 0)
            for tick in 1...16 {
                let near = CGPoint(x: 164 + tick % 4, y: 163)
                try expect(!gesture.trigger(at: near, time: Double(tick)/30, mode: .pause, option: false),
                           "静止和轻微抖动不接管点击")
            }
            return gesture
        }
        var pause = try hold()
        try expect(pause.trigger(at: lift, time: 0.56, mode: .pause, option: false), "长按后拖动")
        try expect(pause.canPresent(at: lift, mode: .pause) && !pause.canPresent(at: top, mode: .pause),
                   "等待访达准备文件期间移到远处时不追着弹盘")
        try expect(!pause.trigger(at: top, time: 2, mode: .pause, option: true), "同一次拖动仅触发一次")
        var drag = WheelGesture(at: center, time: 0)
        try expect(!drag.trigger(at: lift, time: 0.1, mode: .pause, option: false) && drag.finished,
                   "普通拖动在起点就停止跟踪")
        for tick in 4...300 {
            try expect(!drag.trigger(at: top, time: Double(tick)/30, mode: .pause, option: false),
                       "悬停在目标文件夹时不触发")
        }
        var stalled = try hold()
        try expect(!stalled.trigger(at: lift, time: 1, mode: .pause, option: false), "主线程延迟时不突然弹出")
        var leap = try hold()
        try expect(!leap.trigger(at: top, time: 0.56, mode: .pause, option: false), "已快速拖到远处不接管")
        for option in [true,false] {
            var reserved = try hold()
            try expect(!reserved.trigger(at: lift, time: 0.56, mode: .pause, option: option, otherModifier: !option)
                       && reserved.finished, "系统拷贝、移动和组合键优先")
        }
        var key = WheelGesture(at: center, time: 0)
        var quiet = try hold()
        try expect(!quiet.trigger(at: lift, time: 0.56, mode: .menuOnly, option: false) &&
                   !quiet.trigger(at: top, time: 0.8, mode: .menuOnly, option: true) &&
                   !WheelMode.menuOnly.monitorsFinder && WheelMode.pause.monitorsFinder &&
                   WheelMode.option.monitorsFinder && !WheelMode.off.monitorsFinder,
                   "仅菜单栏模式不监听访达，长按和组合键均保留系统行为")
        try expect(!key.trigger(at: top, time: 0.1, mode: .off, option: true), "关闭")
        try expect(!key.trigger(at: top, time: 1, mode: .option, option: false), "仅快捷键")
        try expect(key.trigger(at: top, time: 1.1, mode: .option, option: true), "按键即时触发")
        try expect(key.canPresent(at: top, mode: .option), "明确要求快捷盘时允许远离起点")
        let screen = CGRect(x: -1600, y: 32, width: 1600, height: 940)
        let frame = CGRect(origin: .zero, size: WheelLayout.size)
        var lifetime = WheelLifetime(pressTime: 0)
        func step(_ now: TimeInterval, _ pressed: Bool, point: CGPoint = top, panel: CGRect? = frame,
                  update: TimeInterval? = nil, finder: Bool = false) -> WheelLifetime.Step {
            lifetime.step(now: now, pressed: pressed, point: point, panelFrame: panel,
                          lastDragUpdate: update, finderFrontmost: finder)
        }
        try expect(step(0.3, true, panel: nil) == .stop, "非访达来源不触发")
        try expect(step(0.5, true, panel: nil, finder: true) == .checkGesture, "从访达唤出")
        try expect(step(1.5, true) == .wait && step(60, true) == .wait, "焦点转移后长时间悬停不收盘")
        try expect(step(61, false) == .wait && step(61.1, true) == .wait && step(62, false) == .wait,
                   "短暂松键信号恢复后重置宽限期")
        try expect(step(62.4, false) == .stop, "松手且无拖放回调时清理")
        try expect(step(63, true, point: CGPoint(x: -10, y: 100)) == .stop, "实际离开面板时收起")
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
        let automatic = desk.automatic, path = desk.folderPath
        defer {
            desk.automatic = automatic
            desk.folderPath = path
            desk.wheelPreview?.work.cleanup()
            desk.cleanup()
        }
        desk.folderPath = ""
        desk.automatic = true
        func listing() throws -> Set<String> {
            Set(try FileManager.default.contentsOfDirectory(atPath: f.root.path))
        }
        func preview() async throws -> WheelPreview {
            guard let preview = desk.wheelPreview else { throw DeskError("缺少菜单栏预览") }
            try await BatchTests.wait(preview.work)
            return preview
        }
        do {
            let board = NSPasteboard.withUniqueName()
            defer { board.releaseGlobally() }
            let screenshot = f("表格截图.png")
            try TableVisionTests.sample(screenshot)
            board.setData(try Data(contentsOf: screenshot), forType: .png)
            let before = board.changeCount
            try desk.pastePreview(from: board, tool: .text)
            let card = try await preview()
            let image = card.files[0]
            try expect(card.work.result == nil && card.work.directory == .downloadsDirectory,
                       "截图预览不能自动写入结果，默认下载目录")
            let recognition = try await card.readPageText()
            try expect(recognition.value.contains("Inventory") && board.changeCount == before,
                       "菜单栏可读取截图，未点复制前不改剪贴板")
            let clock = ContinuousClock()
            let started = clock.now
            for _ in 0..<4 {
                let repeated = try await card.readPageText()
                try expect(repeated.value == recognition.value, "再看同一页文字不变")
            }
            print("Menu OCR, four repeat visits: \(started.duration(to: clock.now))")
            card.work.pages[0].correction = "已校对的清单"
            let stale: Void? = try? card.copyPageText(recognition, to: board)
            try expect(stale == nil && board.changeCount == before, "校对后不能复制旧识别结果")
            let corrected = try await card.readPageText()
            try expect(corrected.value == "已校对的清单", "校对优先于原识别内容")
            card.work.pages[0].correction = nil
            board.clearContents()
            board.setString("纯文字", forType: .string)
            do {
                try desk.pastePreview(from: board, tool: .text)
                throw DeskError("不应接受纯文字作为截图")
            } catch {
                try expect(desk.wheelPreview === card, "无效粘贴保留上次预览")
            }
            desk.discardWheel(card)
            try expect(!FileManager.default.fileExists(atPath: image.path), "收起任务后删除临时截图")
            board.clearContents()
            board.writeObjects([a as NSURL, b as NSURL])
            try desk.pastePreview(from: board, tool: .word)
            let files = try await preview()
            try expect(files.work.pages.count == 3 && files.tool == .organize && files.canConfirm,
                       "粘贴文件预览合并，等待确认")
            desk.discardWheel(files)
            print("OK  explicit clipboard preview, screenshot OCR, pasted files and cleanup")
        }
        do {
            let file = try f.pdf("归档材料.pdf", pages: 24)
            let original = try listing()
            try expect(desk.receiveWheel([file], tool: .text), "接收长文档")
            let card = try await preview()
            try expect(card.work.jumpTo("17") && card.page?.number == 16 && card.page?.total == 24,
                       "菜单栏跳到目标页")
            let value = try await card.readPageText()
            try expect(value.value.contains("17") && !card.work.jumpTo("25") && card.page?.number == 16,
                       "识别内容和目标页一致，越界不翻页")
            try expect(card.canConfirm && desk.home && card.work.result == nil && (try listing()) == original,
                       "跳转不打开主窗口，不导出文件")
            desk.discardWheel(card)
            print("OK  long menu preview jumps keep OCR in sync without a file or editor")
        }
        do {
            let source = try f.pdf("Invoice.pdf", pages: 2)
            let original = try listing()
            let board = NSPasteboard.withUniqueName()
            defer { board.releaseGlobally() }
            try expect(desk.receiveWheel([source], tool: .text), "接收快捷盘文字识别")
            let card = try await preview()
            let first = try await card.readPageText()
            try card.copyPageText(first, to: board)
            let copied = board.string(forType: .string) ?? ""
            try expect(copied.contains("1") && !copied.contains("2"), "只复制原稿当前页")
            card.work.turnPreview(by: 1)
            let oldPage: Void? = try? card.copyPageText(first, to: board)
            try expect(oldPage == nil && board.string(forType: .string) == copied, "翻页后不复制前一页的结果")
            let second = try await card.readPageText()
            try card.copyPageText(second, to: board)
            let current = board.string(forType: .string) ?? ""
            try expect(current.contains("2") && !current.contains("1") && (try listing()) == original,
                       "未确认时可复制第二页且无落盘文件")
            card.copyAllText(to: board)
            try await BatchTests.wait(card.work)
            try expect(board.string(forType: .string) == copied + "\n\n" + current &&
                       card.work.current?.id == card.work.pages.last?.id && card.work.result == nil &&
                       (try listing()) == original, "菜单栏按页复制全文，不移动预览，不生成文件")
            card.copyAllText(to: board)
            board.clearContents()
            board.setString("其他应用中刚复制的内容", forType: .string)
            try await BatchTests.wait(card.work)
            try expect(board.string(forType: .string) == "其他应用中刚复制的内容" &&
                       card.work.hint?.contains("剪贴板") == true && card.canConfirm,
                       "长文识别期间在别处复制时保留新内容，卡片仍可导出")
            _ = try f.pdf("Invoice.pdf", pages: 3)
            let changed: Void? = try? card.copyPageText(second, to: board)
            let stalePage = try? await card.readPageText()
            card.copyAllText(to: board)
            try await BatchTests.wait(card.work)
            try expect(changed == nil && stalePage == nil && board.string(forType: .string) == "其他应用中刚复制的内容",
                       "原件变化不复制本页或全文")
            desk.discardWheel(card)
            print("OK  menu OCR page and full copy, busy clipboard, source changes and no implicit output")
        }
        do {
            let out = f("改名交付")
            try FileManager.default.createDirectory(at: out, withIntermediateDirectories: false)
            try expect(desk.receiveWheel([a, b], tool: .organize), "准备预览合并")
            guard let pending = desk.wheelPreview, pending.work.busy != nil else {
                throw DeskError("预览应先异步准备")
            }
            pending.selectDestination(URL.desktopDirectory.path)
            try expect(pending.work.directory.path == URL.desktopDirectory.path && !pending.canConfirm,
                       "准备文件时可先选位置，不可提前导出")
            try expect(pending.beginChoosingFolder(), "读取期间可选择其他文件夹")
            pending.selectDestination("")
            let named = try await preview()
            try expect(named.work.directory.path == URL.desktopDirectory.path && !named.canConfirm,
                       "预览就绪时文件夹选择仍有效，不能重复切换")
            pending.finishChoosingFolder(out)
            try expect(named.work.directory.path == out.path && named.canConfirm && desk.folderPath.isEmpty,
                       "预览就绪后使用选中的其他位置，不改全局默认")
            let occupied = out.appendingPathComponent("部门例会.pdf")
            try before.write(to: occupied)
            try rename("  部门例会.PDF ", owner: desk, card: named)
            let target = named.beginSaveAs()
            try expect(target?.lastPathComponent == "部门例会 (2).pdf", "同名自动编号，粘贴完整名不重复扩展名")
            named.finishSaveAs(nil)
            try expect(named.work.result == nil && named.canConfirm, "改名和取消另存为都不应写文件")
            desk.confirmWheel(named)
            try await BatchTests.wait(named.work)
            try expect(named.work.result == target && (try Data(contentsOf: occupied)) == before &&
                       named.work.result.flatMap { PDFDocument(url: $0)?.pageCount } == 3, "确认后保留旧文件并按输入的名称导出")
            desk.discardWheel(named)
            try expect(desk.receiveWheel([b], tool: .raster), "准备批量图片交付")
            let pictures = try await preview()
            pictures.selectDestination(out.path)
            try rename("../错误位置", owner: desk, card: pictures)
            desk.confirmWheel(pictures)
            try expect(pictures.work.busy == nil && !pictures.canConfirm && pictures.work.result == nil,
                       "文件夹名称不能改变保存位置")
            try rename("清单截图", owner: desk, card: pictures)
            let previous = out.appendingPathComponent("清单截图", isDirectory: true)
            try FileManager.default.createDirectory(at: previous, withIntermediateDirectories: false)
            try expect(pictures.canConfirm && desk.editWheel(pictures), "将自定义文件夹带入详细编辑")
            desk.quickSave()
            try await BatchTests.wait(desk)
            let next = out.appendingPathComponent("清单截图 (2)", isDirectory: true)
            try expect(desk.result?.path == next.path && (try FileManager.default.contentsOfDirectory(atPath: next.path)).count == 2 &&
                       (try FileManager.default.contentsOfDirectory(atPath: previous.path)).isEmpty, "批量新建指定文件夹，原目录不合并不覆盖")
            desk.reset()
            try expect(desk.receiveWheel([b], tool: .text), "准备从另存为失败中恢复")
            let failed = try await preview()
            try expect(failed.beginSaveAs() != nil, "选择名称")
            failed.finishSaveAs(out.appendingPathComponent("已移走/交接记录.txt"))
            try await BatchTests.wait(failed.work)
            try expect(failed.exportFailed, "错误保留在预览内")
            try expect(failed.beginSaveAs()?.lastPathComponent == "交接记录.txt",
                       "保存位置失效后可直接重选文件名和目录")
            failed.finishSaveAs(nil)
            try expect(failed.exportFailed && !failed.canConfirm && failed.work.result == nil,
                       "取消重选后保留错误，不能静默重试")
            try rename("新的交接记录", owner: desk, card: failed)
            failed.selectDestination(out.path)
            try expect(failed.selectAction(.init(tool: .raster, format: .png)) &&
                       failed.selectAction(.init(tool: .text)), "切换工具再返回")
            try expect(failed.beginSaveAs()?.lastPathComponent == "新的交接记录.txt", "切换工具再返回时保留上次填写的文件名")
            failed.finishSaveAs(nil)
            desk.discardWheel(failed)
            let file = out.appendingPathComponent("会议纪要 #2.txt")
            let defaults = desk.folderPath
            try expect(desk.receiveWheel([b], tool: .text), "准备快捷盘另存为")
            let card = try await preview()
            card.work.turnPreview(by: 1)
            let first = card.beginSaveAs()
            try expect(first?.pathExtension == "txt" && !desk.wheelReady && !card.canConfirm,
                       "另存为自动带上后缀，选择期间暂停新拖放")
            card.finishSaveAs(nil)
            try expect(card.canConfirm && card.page?.number == 1 && card.work.result == nil, "取消改名应保留原页")
            try expect(card.beginSaveAs() == first, "可重新改名")
            card.finishSaveAs(file)
            card.finishSaveAs(f("重复提交.txt"))
            try await BatchTests.wait(card.work)
            try expect(card.work.result == file && desk.recent.first == file && desk.folderPath == defaults,
                       "另存为仅影响当前任务")
            try expect(try String(contentsOf: file, encoding: .utf8).contains("2") &&
                       !FileManager.default.fileExists(atPath: f("重复提交.txt").path), "改名保存原文且仅提交一次")
            desk.discardWheel(card)
            try expect(desk.receiveWheel([b], tool: .raster), "准备多页转图")
            let images = try await preview()
            try expect(images.beginSaveAs() == nil && images.canConfirm, "多文件仍使用文件夹，不误写单个文件")
            try expect(desk.recentFolders.first?.path == out.path, "记住刚导出的文件夹")
            images.selectDestination(desk.recentFolders[0].path)
            try expect(images.work.directory.path == out.path && desk.folderPath == defaults && images.work.result == nil,
                       "复用上次目录不改变默认位置，不立即导出")
            desk.discardWheel(images)
            let other = f("其他项目").appendingPathComponent(out.lastPathComponent)
            try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
            for target in [file.deletingLastPathComponent().appendingPathComponent("另一份.txt"),
                           other.appendingPathComponent(file.lastPathComponent)] {
                try expect(desk.receiveWheel([a], tool: .text), "准备同名任务")
                let next = try await preview()
                try expect(next.beginSaveAs() != nil, "允许另存为")
                next.finishSaveAs(target)
                try await BatchTests.wait(next.work)
                desk.discardWheel(next)
            }
            try expect(desk.recentFolders.map(\.path) == [other.path, out.path], "最近位置按完整路径去重、最近的在前")
            try expect(desk.recentTitle(file) != desk.recentTitle(desk.recent[0]) &&
                       desk.recentTitle(desk.recent[1]) == "另一份.txt", "同名显示上级目录，唯一文件名保持简洁")
            desk.clearRecent()
            try expect(desk.recentFolders.isEmpty && desk.recent.isEmpty, "清空导出也清空位置")
            print("OK  menu Save As, cancel with page retained, named output and multiple-file guard")
        }
        let svg = f("透明图标.SVG")
        try #"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 60 30"><rect width="30" height="30" fill="red"/></svg>"#
            .write(to: svg, atomically: true, encoding: .utf8)
        let titles = WheelLayout.actions(for: [svg]).prefix(3).map(\.title)
        try expect(titles == ["转 PDF","转 JPG","转 PNG"], "SVG 显式格式")
        do {
            let drag = WheelTestDrag()
            defer { drag.draggingPasteboard.releaseGlobally() }
            var accepted = 0
            let target = StatusDropView(desk: desk) { accepted += 1 }
            drag.draggingPasteboard.writeObjects([svg as NSURL])
            drag.draggingSourceOperationMask = .move
            try expect(target.draggingEntered(drag).isEmpty, "菜单栏不接受移动原件")
            drag.draggingSourceOperationMask = .copy
            try expect(target.draggingEntered(drag) == .copy, "将 SVG 拖到应用图标")
            for _ in 0..<300 {
                try expect(target.draggingUpdated(drag) == .copy, "停留时保留拖放")
            }
            try expect(desk.wheelPreview == nil && accepted == 0, "仅悬停不导入")
            drag.draggingPasteboard.clearContents()
            drag.draggingPasteboard.writeObjects([a as NSURL])
            try expect(!target.performDragOperation(drag) && accepted == 0, "内容变更取消本次拖放")
            drag.draggingPasteboard.clearContents()
            drag.draggingPasteboard.writeObjects([svg as NSURL])
            _ = target.draggingEntered(drag)
            let before = try listing()
            try expect(target.performDragOperation(drag) && !target.performDragOperation(drag) && accepted == 1,
                       "松开只接收一次")
            let card = try await preview()
            try expect(card.tool == .raster && card.work.options.format == .jpg && desk.home &&
                       card.canConfirm && (try listing()) == before, "直接拖放优先 JPG，保持编辑器隐藏，不立即写入")
            try expect(card.beginChoosingFolder() && target.draggingEntered(drag).isEmpty,
                       "选择保存位置时不覆盖当前任务")
            card.finishChoosingFolder(nil)
            desk.discardWheel(card)
            print("OK  menu bar file drop, stationary hover, copy-only, changed input and duplicate callbacks")
        }
        for format in PictureFormat.allCases {
            let drag = WheelTestDrag()
            defer { drag.draggingPasteboard.releaseGlobally() }
            let target = WheelDropView(desk: desk, dismiss: {})
            try expect(drag.draggingPasteboard.writeObjects([svg as NSURL]), "放入 SVG 测试文件")
            _ = target.draggingEntered(drag)
            drag.draggingLocation = format == .jpg ? CGPoint(x: 245,y:245) : CGPoint(x:274,y:164)
            let initial = try listing()
            try expect(target.performDragOperation(drag), "SVG 拖入")
            try expect(desk.wheelPreview?.work.options.format == format, "预览加载时立即显示所选格式")
            let result = try await preview()
            try expect(result.canConfirm && result.work.options.format == format && (try listing()) == initial,
                       result.work.error ?? "SVG 需先预览，再确认")
            let other: PictureFormat = format == .jpg ? .png : .jpg
            try expect(result.selectAction(WheelAction(tool: .raster, format: other)) &&
                       result.work.options.format == other && result.canConfirm,
                       "SVG 可在菜单栏更改图片格式")
            try expect(result.selectAction(WheelAction(tool: .raster, format: format)) &&
                       (try listing()) == initial, "切回原格式也不落盘")
            desk.confirmWheel(result)
            try await BatchTests.wait(result.work)
            guard let output = result.work.result else { throw DeskError(result.work.error ?? "SVG 导出失败") }
            try expect(output.pathExtension == format.rawValue.lowercased() && NSImage(contentsOf:output) != nil,
                       "快捷盘输出匹配所选格式")
            desk.discardWheel(result)
        }
        desk.load([svg])
        try await BatchTests.wait(desk)
        try expect(desk.tool == .raster && desk.options.format == .jpg, "默认 SVG 转 JPG")
        desk.chooseSearchResult(.raster, query: "SVG → PNG")
        try expect(desk.options.format == .png && desk.result == nil,
                   "编辑器搜索 PNG 时应直接切到所选格式并保留预览")
        desk.chooseSearchResult(.raster, query: "转图片")
        try expect(desk.options.format == .png, "没有明确格式时保留当前选择")
        desk.chooseSearchResult(.raster, query: "PDF to JPEG")
        try expect(desk.options.format == .jpg, "搜索 JPEG 应选择 JPG")
        desk.reset()
        desk.chooseSearchResult(.raster, query: "SVG 转为 PNG")
        try expect(desk.chosenTool?.format == .png && desk.home,
                   "首页搜索在选择文件前保留格式")
        desk.chosenTool = nil
        desk.folderPath = ""
        let dragInfo = WheelTestDrag()
        defer { dragInfo.draggingPasteboard.releaseGlobally() }
        var presented = 0
        var dismissals = 0
        let wheel = WheelDropView(desk: desk, onAccepted: { presented += 1 }, dismiss: { dismissals += 1 })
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
        let beforeExit = dismissals
        wheel.draggingExited(dragInfo)
        try expect(dismissals == beforeExit, "指针还在快捷盘内，不能因为临时退出回调关盘")
        try expect(wheel.draggingEntered(dragInfo) == .copy && wheel.selected == 0, "重新进入后保持选择")
        try expect(wheel.wantsPeriodicDraggingUpdates(), "静止时持续跟踪拖放")
        lifetime = WheelLifetime(pressTime: ProcessInfo.processInfo.systemUptime)
        for i in 0..<30 {
            try await Task.sleep(for: .milliseconds(100))
            try expect(wheel.draggingUpdated(dragInfo) == .copy && wheel.selected == 0, "悬停保持高亮")
            try expect(step(ProcessInfo.processInfo.systemUptime, i < 15, update: wheel.lastDragUpdate) == .wait,
                       "访达失焦或触控板按键松开时，仍在进行的拖放不应被打断")
            try expect(dismissals == beforeExit && presented == 0 && desk.busy == nil, "悬停不能关盘或提前执行")
        }
        dragInfo.draggingLocation = CGPoint(x: 274, y: 164)
        try expect(wheel.draggingUpdated(dragInfo) == .copy && wheel.selected == 2,
                   "长时间悬停后仍可切换工具")
        dragInfo.draggingLocation = center
        try expect(!wheel.performDragOperation(dragInfo) && desk.busy == nil && presented == 0, "移回中心无操作")
        _ = wheel.draggingEntered(dragInfo)
        dragInfo.draggingLocation = top
        try expect(wheel.draggingUpdated(dragInfo) == .copy, "重新拖入")
        try await Task.sleep(for: .seconds(2))
        try expect(step(ProcessInfo.processInfo.systemUptime, true, update: wheel.lastDragUpdate) == .wait,
                   "无更新回调时按住也可继续悬停")
        let originalFiles = try listing()
        try expect(wheel.performDragOperation(dragInfo) && !wheel.performDragOperation(dragInfo) && presented == 1, "仅执行一次")
        let merge = try await preview()
        try expect(try listing() == originalFiles && desk.home && desk.pages.isEmpty && merge.canConfirm, "首页自动导出不能影响快捷盘")
        try expect(merge.work.pages.first?.source == b && merge.work.pages.last?.source == a, "按拖入次序合并")
        merge.work.turnPreview(by: 1)
        let active = merge.work.selected
        try expect(merge.groupings == [.together, .perSource, .perPage] &&
                   merge.selectGrouping(.perSource) && merge.beginSaveAs() == nil &&
                   (try merge.work.job()).groups.map(\.count) == [2,1], "按原文件分成两份")
        try expect(merge.selectAction(WheelAction(tool: .text)) && merge.selectAction(WheelAction(tool: .organize)) &&
                   merge.work.options.grouping == .perSource, "切回原工具应保留按文件的选择")
        try expect(merge.selectGrouping(.perPage) && (try merge.work.job()).groups.count == 3 &&
                   merge.selectGrouping(.together) && merge.work.selected == active &&
                   (try listing()) == originalFiles, "调整份数保留当前页，确认前不写文件")
        try expect(merge.beginSaveAs() != nil && !merge.selectGrouping(.perPage), "另存为期间锁定份数")
        merge.finishSaveAs(nil)
        desk.confirmWheel(merge)
        desk.confirmWheel(merge)
        try expect(!desk.receiveWheel([a], tool: .crop), "导出中不可替换任务")
        try await BatchTests.wait(merge.work)
        try expect(merge.work.result.flatMap { PDFDocument(url: $0)?.pageCount } == 3 &&
                   desk.recent.first == merge.work.result && desk.result == nil, merge.work.error ?? "菜单栏合并结果")
        desk.confirmWheel(merge)
        try expect(try listing().count == originalFiles.count + 1 && merge.work.busy == nil, "重复确认只写一次")
        try expect(try Data(contentsOf: a) == before, "原件不变")
        try expect(desk.receiveWheel([a], tool: .crop), "可继续裁剪")
        let crop = try await preview()
        try expect(!crop.canConfirm && desk.home && desk.editWheel(crop), "裁剪需主动打开详细编辑")
        try expect(desk.tool == .crop && !desk.home && desk.result == nil, "裁剪进入预览")
        try expect(!desk.receiveWheel([b], tool: .split) && desk.pages.count == 1, "保护编辑现场")
        desk.reset()
        dragInfo.draggingLocation = center
        _ = wheel.draggingEntered(dragInfo)
        dragInfo.draggingLocation = top
        dragInfo.draggingPasteboard.clearContents()
        dragInfo.draggingPasteboard.writeObjects([a as NSURL])
        try expect(!wheel.performDragOperation(dragInfo) && desk.busy == nil, "来源切换后取消")
        desk.automatic = false
        try expect(desk.receiveWheel([b, a], tool: .organize), "手动预览")
        let manual = try await preview()
        manual.work.turnPreview(by: 1)
        try expect(manual.page?.number == 1 && manual.page?.total == 3 && desk.home, "菜单栏独立翻页")
        manual.selectDestination(URL.desktopDirectory.path)
        try expect(manual.work.directory.path == URL.desktopDirectory.path && desk.folderPath.isEmpty, "一键切换桌面")
        manual.selectDestination(URL.downloadsDirectory.path)
        try expect(manual.work.directory.path == URL.downloadsDirectory.path && manual.page?.number == 1, "切换下载时保留当前页")
        manual.selectDestination("")
        try expect(manual.work.directory.path == f.root.path, "恢复原文件夹")
        let destination = f("导出 记录 #1")
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: false)
        try expect(manual.beginChoosingFolder() && !manual.beginChoosingFolder(), "文件夹选择器不重复打开")
        try expect(!manual.selectAction(WheelAction(tool: .text)), "选择位置时不切换任务")
        desk.confirmWheel(manual)
        try expect(manual.work.busy == nil && !desk.wheelReady && !desk.editWheel(manual), "选择期间暂停导出与移交")
        manual.finishChoosingFolder(destination)
        try expect(manual.beginChoosingFolder(), "支持重选")
        manual.finishChoosingFolder(nil)
        try expect(manual.work.directory.path == destination.path && manual.page?.number == 1, "取消选择保留路径和页码")
        let session = manual.work.temp, pageIDs = manual.work.pages.map(\.id)
        try expect(manual.selectAction(WheelAction(tool: .text)) && manual.canConfirm &&
                   manual.work.tool == .text && manual.page?.number == 1,
                   "预览即切换到文字识别")
        let proof = try await manual.readPageText()
        manual.work.turnPreview(by: 1)
        try expect(manual.sourceTitle.contains(a.lastPathComponent), "多文件翻页时标题指向当前原件")
        manual.work.turnPreview(by: -1)
        try expect(manual.selectAction(WheelAction(tool: .organize)) && manual.canConfirm,
                   "切回合并后可直接确认")
        try expect(manual.work.directory.path == destination.path && manual.page?.number == 1,
                   "切回合并保留原目录与页码")
        try expect(manual.work.temp == session && manual.work.pages.map(\.id) == pageIDs &&
                   manual.work.result == nil, "切回合并沿用同一转换结果")
        let privateBoard = NSPasteboard.withUniqueName()
        defer { privateBoard.releaseGlobally() }
        let stale: Void? = try? manual.copyPageText(proof, to: privateBoard)
        try expect(stale == nil, "切换后不可复制旧识别结果")
        try expect(desk.editWheel(manual) && desk.index == 1 && desk.pages.count == 3 && desk.result == nil, "详细编辑接续当前页")
        try expect(desk.directory.path == destination.path, "详细编辑接续保存位置")
        desk.quickSave()
        try await BatchTests.wait(desk)
        try expect(desk.result?.deletingLastPathComponent().path == destination.path, "详细编辑实际写入选定目录")
        desk.reset()
        try expect(desk.folderPath.isEmpty && Desk().folderPath.isEmpty, "不改变首页或重启后的默认目录")
        try expect(desk.receiveWheel([a, b], tool: .organize), "测试无效保存位置")
        let retry = try await preview()
        retry.selectDestination(f("失效的文件夹").path)
        desk.confirmWheel(retry)
        try expect(retry.exportFailed && !retry.canConfirm && retry.work.result == nil, "目录不可写时保留预览")
        let volatile = retry.work.temp.appendingPathComponent("待清理的子目录", isDirectory: true)
        try FileManager.default.createDirectory(at: volatile, withIntermediateDirectories: true)
        retry.selectDestination(volatile.path)
        desk.confirmWheel(retry)
        try await BatchTests.wait(retry.work)
        try expect(retry.exportFailed && retry.work.result == nil &&
                   (try FileManager.default.contentsOfDirectory(atPath: volatile.path)).isEmpty,
                   "不要把结果保存到关闭预览就会清理的工作目录")
        retry.selectDestination(destination.path)
        try expect(retry.canConfirm && !retry.exportFailed, "重选目录即可恢复确认")
        desk.confirmWheel(retry)
        retry.selectDestination("")
        try await BatchTests.wait(retry.work)
        try expect(retry.work.result?.deletingLastPathComponent().path == destination.path &&
                   retry.work.directory.path == destination.path, "导出中不可改写目标目录")
        desk.discardWheel(retry)
        print("OK  Wheel destinations, picker cancel, edit handoff, failed folder retry and default isolation")
        try expect(desk.receiveWheel([f("不存在.pdf")], tool: .compress), "接收失效文件")
        let broken = try await preview()
        try expect(broken.work.error != nil && !broken.canConfirm && desk.error == nil, "错误留在菜单栏")
        try before.write(to: broken.files[0])
        try expect(desk.retryWheel(broken) && !desk.retryWheel(broken), "恢复云盘文件后原地重试，不重复加载")
        try await BatchTests.wait(broken.work)
        try expect(broken.canConfirm && broken.work.result == nil && broken.work.pages.count == 1 &&
                   !desk.retryWheel(broken), "恢复文件只加载预览并等待确认")
        desk.discardWheel(broken)
        try expect(!desk.retryWheel(broken), "不重试已经关闭的卡片")
        if WordConverter.hasOffice {
            desk.automatic = true
            let (doc, _) = try AssemblyTests.sample(f.root)
            let files = try listing()
            try expect(desk.receiveWheel([doc], tool: .word), "Word 拖放")
            let word = try await preview()
            try expect(try listing() == files && desk.home && word.canConfirm, word.work.error ?? "Word 预览不能写入成品")
            guard let proof = word.page, let source = word.work.current?.source else { throw DeskError("缺少 Word 页面") }
            try expect(try proof.request.render().size.height > 0 && source.path.hasPrefix(word.work.temp.path + "/"), "渲染临时 PDF")
            try expect(desk.editWheel(word) && desk.current?.source == source && desk.original(desk.pages[0]) == doc, "详细编辑复用 Word 排版")
            word.work.cleanup()
            try expect(try listing() == files && FileManager.default.fileExists(atPath: source.path), "移交后不重复转换、不输出")
            desk.reset()
            try expect(!FileManager.default.fileExists(atPath: source.path), "编辑完成后清理")
            try expect(desk.receiveWheel([doc], tool: .word), "再次预览")
            let cancel = try await preview()
            desk.discardWheel(cancel)
            desk.confirmWheel(cancel)
            try expect(try listing() == files && !FileManager.default.fileExists(atPath: cancel.work.temp.path), "取消删除临时文件并拒绝过期确认")
            try expect(desk.receiveWheel([doc], tool: .word), "确认导出 Word")
            let save = try await preview()
            let expected = try FileManager.default.contentsOfDirectory(atPath: destination.path).count
            save.selectDestination(destination.path)
            try expect(try listing() == files && FileManager.default.contentsOfDirectory(atPath: destination.path).count == expected,
                       "选择文件夹不导出")
            desk.confirmWheel(save)
            try await BatchTests.wait(save.work)
            try expect(try listing() == files && save.work.result?.deletingLastPathComponent().path == destination.path &&
                       FileManager.default.contentsOfDirectory(atPath: destination.path).count == expected + 1 &&
                       save.work.result.flatMap { PDFDocument(url: $0)?.pageCount } == proof.total &&
                       desk.home && desk.pages.isEmpty, save.work.error ?? "确认生成与预览页数一致的 PDF")
            print("OK  Word wheel preview, render, edit handoff, cancel, cleanup and confirmed PDF")
        }
        print("OK  Finder wheel holds, focus change, cancellation, delayed drop, preview, merge, crop and edit guard")
    }
}
