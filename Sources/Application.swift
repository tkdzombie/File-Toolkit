import AppKit
import SwiftUI
import Combine

@MainActor
final class ToolkitApplication: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuItemValidation {
    let desk = Desk(wordEngine: .preferred)
    private lazy var status = WheelStatus(desk: desk) { [weak self] in self?.showWindow() }
    private lazy var wheel = FinderWheel(desk: desk) { [weak self] in
        DispatchQueue.main.async { self?.status.show() }
    }
    private var wheelSetting: AnyCancellable?
    var window: NSWindow!
    func applicationDidFinishLaunching(_ notification: Notification) {
        menus()
        let area = NSScreen.main?.visibleFrame.size ?? CGSize(width: 1020, height: 740)
        let rect = NSRect(x: 0, y: 0, width: min(1020, area.width - 40), height: min(674, area.height - 66))
        window = NSWindow(contentRect: rect, styleMask: [.titled, .closable, .miniaturizable, .resizable],
                          backing: .buffered, defer: false)
        window.title = "File Toolkit"
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.backgroundColor = NSColor(Color.paperBG)
        window.isReleasedWhenClosed = false
        window.contentMinSize = NSSize(width: 885, height: 575)
        window.delegate = self
        window.contentView = NSHostingView(rootView: Root().environmentObject(desk))
        desk.window = window
        wheelSetting = desk.$wheelMode.sink { [weak self] mode in
            self?.wheel.apply(mode)
            self?.status.update(mode)
        }
        window.center()
        #if DEBUG
        if CommandLine.arguments.contains("--compact") { window.setContentSize(window.contentMinSize); window.center() }
        #else
        window.setFrameAutosaveName("FileToolkitWindow")
        #endif
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
    func application(_ application: NSApplication, open urls: [URL]) {
        window?.makeKeyAndOrderFront(nil)
        if !desk.canReceive { NSApp.reply(toOpenOrPrint: .failure); return }
        desk.receive(urls)
        NSApp.reply(toOpenOrPrint: .success)
    }
    func showWindow() {
        NSApp.unhide(nil)
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showWindow()
        return false
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { desk.wheelMode == .off }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if desk.busy != nil || desk.wheelPreview?.work.busy != nil { NSSound.beep(); return .terminateCancel }
        return canClose() ? .terminateNow : .terminateCancel
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if desk.busy != nil { NSSound.beep(); return false }
        if !canClose() { return false }
        desk.reset()
        return true
    }
    func canClose() -> Bool {
        if desk.form != nil || desk.proof != nil || desk.activeDraft != nil || desk.deliveryDraft != nil || desk.exportOnDismiss {
            NSSound.beep()
            return false
        }
        guard desk.hasPendingEdits || !desk.pending.isEmpty else { return true }
        let alert = NSAlert()
        let queued = !desk.pending.isEmpty
        alert.messageText = queued ? "还有 \(desk.pending.count) 项等待处理" : "结束当前编辑？"
        let edits = desk.hasPendingEdits ? "未导出的页面调整会丢失，原文件不受影响。" : ""
        alert.informativeText = queued ? "关闭会取消等待中的任务。\(edits)" : edits
        alert.addButton(withTitle: "继续编辑")
        alert.addButton(withTitle: queued ? "取消排队并关闭" : "结束编辑")
        guard alert.runModal() == .alertSecondButtonReturn else { return false }
        if queued { desk.cancelAll() }
        return true
    }
    func applicationWillTerminate(_ notification: Notification) {
        wheel.apply(.off)
        status.hide()
        desk.wheelPreview?.work.cleanup()
        desk.cleanup()
    }

    @objc func openFile() { showWindow(); desk.chooseFiles() }
    @objc func showTools() { desk.searchPresented = true }
    @objc func findInDocument() { desk.openSearch() }
    @objc func nextMatch() { desk.nextHit(1) }
    @objc func previousMatch() { desk.nextHit(-1) }
    @objc func runQuick() { desk.quickSave() }
    @objc func printFile() { desk.printDocument() }
    @objc func copyPageImage() {
        guard window.attachedSheet == nil else { return }
        desk.copyPreviewImage()
    }
    @objc func copyItem() {
        if desk.editPicture != nil { desk.copyIllustration(); return }
        if let text = window.attachedSheet?.firstResponder as? NSTextView ?? window.firstResponder as? NSTextView {
            text.copy(nil)
        } else if window.attachedSheet == nil {
            if desk.area != nil { desk.copyArea() }
            else if desk.selectedText != nil { desk.copySelection() }
            else { desk.copyResult() }
        }
    }
    @objc func pasteItem() {
        if let field = window.attachedSheet?.firstResponder as? NSTextView ?? window.firstResponder as? NSTextView {
            field.paste(nil)
        } else { desk.pasteFiles() }
    }
    @objc func exportFile() { desk.chooseOutput() }
    @objc func goHome() { desk.requestHome() }
    private var focusedText: NSTextView? {
        (window.attachedSheet ?? window).firstResponder as? NSTextView
    }
    @objc func undoPage() {
        if let editor = focusedText {
            if let manager = editor.undoManager, manager.canUndo { manager.undo() }
        } else if window.attachedSheet == nil { desk.undo() }
    }
    @objc func redoPage() {
        if let editor = focusedText {
            if let manager = editor.undoManager, manager.canRedo { manager.redo() }
        } else if window.attachedSheet == nil { desk.redo() }
    }
    @objc func duplicatePage() {
        if desk.overview { desk.duplicateSelection() }
        else if let id = desk.selected { desk.duplicate(id) }
    }
    @objc func rotatePage() {
        if desk.overview { desk.rotateSelection() }
        else if let id = desk.selected { desk.rotate(id) }
    }
    @objc func showBoard() { window.makeFirstResponder(nil); desk.overview = true }
    @objc func toggleArea() { desk.toggleArea() }
    @objc func showDetail() { window.makeFirstResponder(nil); desk.overview = false }
    @objc func jumpToPage() { window.makeFirstResponder(nil); desk.focusJump = UUID() }
    @objc func earlierPage() { desk.turnPreview(by:-1) }
    @objc func laterPage() { desk.turnPreview(by:1) }
    @objc func enlargePage() { desk.zoomBy(1.4) }
    @objc func shrinkPage() { desk.zoomBy(1/1.4) }
    @objc func fitPage() { desk.zoom = 1 }
    @objc func selectEverything() {
        if let text = window.attachedSheet?.firstResponder as? NSTextView ?? window.firstResponder as? NSTextView {
            text.selectAll(nil)
        } else if desk.tool == .extract && window.attachedSheet == nil { desk.setMediaChoice(.all) }
        else if desk.splittingOffice && window.attachedSheet == nil { desk.chooseAssembly(.all) }
        else if desk.tool == .sheetRows && window.attachedSheet == nil { desk.setPicks(.all) }
        else if desk.overview { desk.selectAllPages() }
        else if window.attachedSheet == nil { (window.firstResponder as? SelectionView)?.selectPage() }
    }
    @objc func showHelp() { desk.help = true }
    @objc func makeCode() { desk.codeMaker = true }
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        guard let window, desk.busy == nil else { return false }
        if item.action == #selector(copyItem) {
            if desk.editPicture != nil { return true }
            if let sheet = window.attachedSheet { return sheet.firstResponder is NSTextView }
            return window.firstResponder is NSTextView || desk.area != nil || desk.selectedText != nil || desk.result != nil
        }
        if item.action == #selector(pasteItem) { return window.attachedSheet == nil || window.attachedSheet?.firstResponder is NSTextView }
        if item.action == #selector(selectEverything) {
            if let sheet = window.attachedSheet { return sheet.firstResponder is NSTextView }
            return desk.media != nil || desk.overview || desk.splittingOffice || desk.rowWork != nil || window.firstResponder is NSTextView || window.firstResponder is SelectionView
        }
        if let editor = focusedText {
            if item.action == #selector(undoPage) { return editor.undoManager?.canUndo == true }
            if item.action == #selector(redoPage) { return editor.undoManager?.canRedo == true }
        }
        guard window.attachedSheet == nil else { return false }
        if item.action == #selector(copyPageImage) {
            return desk.offersPageImage && desk.copyingPage == nil && desk.proof == nil
        }
        if item.action == #selector(undoPage) { return !desk.history.isEmpty }
        if item.action == #selector(redoPage) { return !desk.future.isEmpty }
        if item.action == #selector(openFile) || item.action == #selector(showHelp) || item.action == #selector(showTools)
            || item.action == #selector(makeCode) { return true }
        if desk.tool == .officeAssembly || desk.tool == .sheetRows {
            if item.action == #selector(runQuick) || item.action == #selector(exportFile) {
                return !desk.home && (try? desk.job()) != nil
            }
            return item.action == #selector(goHome) || item.action == #selector(findInDocument)
        }
        if desk.tool == .extract {
            if item.action == #selector(runQuick) || item.action == #selector(exportFile) {
                return desk.media?.included.isEmpty == false
            }
            return item.action == #selector(goHome) || item.action == #selector(findInDocument)
        }
        if item.action == #selector(printFile) { return !desk.home && desk.area == nil && desk.tool?.printable == true }
        if item.action == #selector(toggleArea) {
            item.state = desk.area == nil ? .off:.on
            return desk.supportsArea
        }
        if item.action == #selector(enlargePage) { return !desk.home && !desk.overview && desk.zoom < 12 }
        if item.action == #selector(shrinkPage) || item.action == #selector(fitPage) {
            return !desk.home && !desk.overview && desk.zoom > 1
        }
        if item.action == #selector(nextMatch) || item.action == #selector(previousMatch) {
            return !desk.home && desk.tool == .find && !desk.find.hits.isEmpty
        }
        return !desk.home
    }
    func menus() {
        let bar = NSMenu()
        func group(_ title: String) -> NSMenu {
            let item = NSMenuItem()
            let result = NSMenu(title: title)
            bar.addItem(item)
            item.submenu = result
            return result
        }
        func action(_ menu: NSMenu, _ title: String, _ selector: Selector, _ key: String = "", own: Bool = false) {
            let item = menu.addItem(withTitle: title, action: selector, keyEquivalent: key)
            if own { item.target = self }
        }
        let app = group("File Toolkit")
        action(app, "关于 File Toolkit", #selector(NSApplication.orderFrontStandardAboutPanel(_:)))
        app.addItem(.separator())
        action(app, "隐藏 File Toolkit", #selector(NSApplication.hide(_:)), "h")
        action(app, "全部显示", #selector(NSApplication.unhideAllApplications(_:)))
        app.addItem(.separator())
        action(app, "退出 File Toolkit", #selector(NSApplication.terminate(_:)), "q")
        let file = group("文件")
        action(file, "添加文件…", #selector(openFile), "o", own: true)
        action(file, "搜索工具…", #selector(showTools), "k", own: true)
        action(file, "生成二维码或条形码…", #selector(makeCode), own:true)
        action(file, "快速导出", #selector(runQuick), "s", own: true)
        action(file, "另存为…", #selector(exportFile), "s", own: true)
        file.items.last?.keyEquivalentModifierMask = [.command, .shift]
        action(file, "打印…", #selector(printFile), "p", own: true)
        file.addItem(.separator())
        action(file, "返回首页", #selector(goHome), "n", own: true)
        action(file, "关闭窗口", #selector(NSWindow.performClose(_:)), "w")
        let edit = group("编辑")
        action(edit, "撤销", #selector(undoPage), "z", own: true)
        action(edit, "重做", #selector(redoPage), "z", own: true)
        edit.items.last?.keyEquivalentModifierMask = [.command, .shift]
        action(edit, "复制当前页", #selector(duplicatePage), "d", own: true)
        action(edit, "向右旋转页面", #selector(rotatePage), "r", own: true)
        edit.addItem(.separator())
        action(edit, "剪切", #selector(NSText.cut(_:)), "x")
        action(edit, "拷贝", #selector(copyItem), "c", own:true)
        action(edit, "复制当前页为图片", #selector(copyPageImage), "c", own: true)
        edit.items.last?.keyEquivalentModifierMask = [.command, .shift]
        action(edit, "粘贴", #selector(pasteItem), "v", own: true)
        action(edit, "全选", #selector(selectEverything), "a", own:true)
        action(edit, "框选提取", #selector(toggleArea), "a", own:true)
        edit.items.last?.keyEquivalentModifierMask = [.command,.shift]
        edit.addItem(.separator())
        action(edit, "查找文字…", #selector(findInDocument), "f", own:true)
        action(edit, "查找下一个", #selector(nextMatch), "g", own:true)
        action(edit, "查找上一个", #selector(previousMatch), "g", own:true)
        edit.items.last?.keyEquivalentModifierMask = [.command,.shift]
        let view = group("显示")
        action(view, "单页预览", #selector(showDetail), "1", own:true)
        action(view, "页面总览", #selector(showBoard), "2", own:true)
        view.addItem(.separator())
        action(view, "跳转到…", #selector(jumpToPage), "j", own:true)
        action(view, "上一页", #selector(earlierPage), "[", own:true)
        action(view, "下一页", #selector(laterPage), "]", own:true)
        view.addItem(.separator())
        action(view, "放大", #selector(enlargePage), "=", own:true)
        action(view, "放大", #selector(enlargePage), "+", own:true)
        view.items.last?.isHidden = true
        view.items.last?.allowsKeyEquivalentWhenHidden = true
        action(view, "缩小", #selector(shrinkPage), "-", own:true)
        action(view, "适合窗口", #selector(fitPage), "0", own:true)
        let windows = group("窗口")
        action(windows, "最小化", #selector(NSWindow.performMiniaturize(_:)), "m")
        action(windows, "缩放", #selector(NSWindow.performZoom(_:)))
        NSApp.windowsMenu = windows
        action(group("帮助"), "使用 File Toolkit", #selector(showHelp), "/", own: true)
        NSApp.mainMenu = bar
    }
}

#if !TESTING
@main
enum Main {
    @MainActor static func main() {
        if CommandLine.arguments.dropFirst().first == "--self-check" {
            do {
                let bundled = CommandLine.arguments.contains("--require-bundled-office")
                if bundled && !WordConverter.usesBundledOffice { throw DeskError("未找到内置 Office 组件。") }
                try BundleCheck.run(requireOffice:bundled)
                print("PASS  File Toolkit")
            } catch {
                FileHandle.standardError.write(Data("FAIL  \(error.localizedDescription)\n".utf8))
                exit(1)
            }
            return
        }
        let application = NSApplication.shared
        let delegate = ToolkitApplication()
        application.setActivationPolicy(.regular)
        application.delegate = delegate
        withExtendedLifetime(delegate) { application.run() }
    }
}
#endif
