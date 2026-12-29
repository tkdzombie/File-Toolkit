import AppKit
import Combine
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class WheelPreview {
    let work: Desk
    let files: [URL]
    let tool: Tool
    private var receipt: AnyCancellable?
    private enum Picker { case folder, file(ExportJob) }
    private var picker: Picker?
    var choosingDestination: Bool { picker != nil }
    private var chosenName: String?
    private var attemptedExport = false

    init(work: Desk, files: [URL], tool: Tool, remember: @escaping (URL) -> Void) {
        self.work = work
        self.files = files
        self.tool = Tool.resolved(tool, files: files)
        receipt = work.$result.compactMap { $0 }.sink(receiveValue: remember)
    }

    fileprivate var readyJob: ExportJob? {
        guard !choosingDestination, work.busy == nil, work.error == nil, work.result == nil, work.tool == tool,
              !work.pages.isEmpty, work.rowWork?.automatic != false else { return nil }
        let preset = work.presets[tool] != nil && !(tool == .organize && files.count == 1)
        guard preset || Tool.shouldRun(tool, files: files) else { return nil }
        return try? work.job()
    }

    var canConfirm: Bool { readyJob != nil }
    var exportFailed: Bool { attemptedExport && work.error != nil }

    func export() {
        guard let job = readyJob else { return }
        attemptedExport = true
        if let chosenName {
            // A previous Save As approval never authorizes replacing a file on retry.
            let target = ExportJob.available(in: work.directory, name: chosenName)
            work.save(job, to: target, replace: false)
        } else {
            work.quickSave()
        }
    }

    func beginSaveAs() -> URL? {
        guard let job = readyJob, !job.producesFolder, let batch = job.groups.first else { return nil }
        picker = .file(job)
        return ExportJob.available(in: work.directory, name: chosenName ?? job.name(batch, number: 0))
    }

    func finishSaveAs(_ file: URL?) {
        guard case .file(let job) = picker else { return }
        picker = nil
        guard let file else { return }
        attemptedExport = true
        chosenName = file.lastPathComponent
        work.folderPath = file.deletingLastPathComponent().path
        work.save(job, to: file)
    }

    func selectDestination(_ path: String) {
        guard !choosingDestination, work.busy == nil, work.result == nil else { return }
        work.folderPath = path
        if exportFailed { work.error = nil }
    }

    func beginChoosingFolder() -> Bool {
        guard !choosingDestination, work.busy == nil, work.result == nil else { return false }
        picker = .folder
        return true
    }

    func finishChoosingFolder(_ folder: URL?) {
        guard case .folder = picker else { return }
        picker = nil
        if let folder { selectDestination(folder.path) }
    }

    struct PageText {
        let value: String
        fileprivate let id: UUID
        fileprivate let snapshot: InputSnapshot
    }

    // A large scan should cost one page of work to preview. Never touch the
    // clipboard until the user chooses Copy on the same page.
    func readPageText() async throws -> PageText {
        guard tool == .text, let sheet = work.current, work.busy == nil else { throw CancellationError() }
        let force = work.options.forceOCR
        let task = Task.detached(priority: .userInitiated) {
            let snapshot = try InputSnapshot([sheet])
            let value = try TextEngine.text([sheet], forceOCR: force)
            try Task.checkCancellation()
            try snapshot.validate()
            return PageText(value: value, id: sheet.id, snapshot: snapshot)
        }
        let text = try await withTaskCancellationHandler {
            try await task.value
        } onCancel: { task.cancel() }
        try Task.checkCancellation()
        guard work.current?.id == text.id else { throw CancellationError() }
        return text
    }

    func copyPageText(_ text: PageText, to board: NSPasteboard = .general) throws {
        guard tool == .text, work.current?.id == text.id, work.busy == nil, work.result == nil else {
            throw DeskError("当前页面已改变。")
        }
        try text.snapshot.validate()
        board.clearContents()
        guard board.setString(text.value, forType: .string) else { throw DeskError("无法复制文字。") }
    }

    var page: PagedPreview? {
        guard let sheet = work.current, !sheet.isOfficePlaceholder else { return nil }
        let proof = tool.paged ? (try? work.job(editingDelivery: true))?.pagedPreview(
            focus: sheet.id, position: work.proofIndex) : nil
        var request = proof?.request ?? PreviewArea.request(for: sheet, tool: tool, desk: work)
        request.pixels = 900
        return PagedPreview(number: proof?.number ?? work.index, total: proof?.total ?? work.pages.count,
                            focus: sheet.id, request: request)
    }
}

private struct WheelTextPage: View {
    @ObservedObject var work: Desk
    let preview: WheelPreview
    let page: PagedPreview
    @LocalState private var text: WheelPreview.PageText?
    @LocalState private var issue: String?
    @LocalState private var original = false
    @LocalState private var copied = false

    var body: some View {
        VStack(spacing: 6) {
            HStack {
                Button(original ? "查看文字" : "查看原稿") { original.toggle() }
                    .buttonStyle(.plain).foregroundStyle(Color.linkInk)
                Spacer()
                Button {
                    guard let text else { return }
                    do {
                        try preview.copyPageText(text)
                        copied = true
                    } catch {
                        self.text = nil
                        copied = false
                        original = false
                        issue = error.localizedDescription
                    }
                } label: {
                    Label(copied ? "已复制" : page.total > 1 ? "复制本页" : "复制文字",
                          systemImage: copied ? "checkmark" : "doc.on.doc")
                }.disabled(text == nil)
            }
            Group {
                if original {
                    PreviewImage(request: page.request) { image in
                        Image(nsImage: image).resizable().scaledToFit()
                    }
                } else if let text {
                    ScrollView {
                        Text(String(text.value.prefix(6000))).textSelection(.enabled)
                            .lineSpacing(4).frame(maxWidth: .infinity, alignment: .leading)
                        if text.value.utf8.count > 6000 && text.value.count > 6000 {
                            Text("显示前 6000 字，复制时包含本页全文").font(.caption).foregroundStyle(Color.dim)
                        }
                    }
                } else if let issue {
                    Text(issue).multilineTextAlignment(.center).foregroundStyle(Color.dim)
                } else {
                    ProgressView("正在识别本页…").controlSize(.small)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
            HStack(spacing: 10) {
                IconButton("chevron.left", "上一页") { work.turnPreview(by: -1) }.disabled(page.number == 0)
                Text("\(page.number + 1) / \(page.total)").monospacedDigit().foregroundStyle(Color.dim)
                IconButton("chevron.right", "下一页") { work.turnPreview(by: 1) }.disabled(page.number + 1 == page.total)
            }
        }
        .padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 3)
        .task {
            do { text = try await preview.readPageText() }
            catch is CancellationError { return }
            catch { issue = error.localizedDescription }
        }
    }
}

struct WheelCard: View {
    static let size = CGSize(width: 352, height: 438)
    @ObservedObject var owner: Desk
    @ObservedObject var work: Desk
    let preview: WheelPreview
    let close: () -> Void
    let edit: () -> Void
    let chooseFolder: () -> Void
    let saveAs: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: preview.tool.symbol).font(.system(size: 18, weight: .medium))
                    .foregroundStyle(Color.linkInk).frame(width: 38, height: 38)
                    .background(Color.linkInk.opacity(0.09), in: RoundedRectangle(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 3) {
                    Text(preview.tool == .raster ? "转 " + work.options.format.rawValue : preview.tool.title).font(.system(size: 15, weight: .semibold))
                    let name = preview.files.first?.lastPathComponent ?? ""
                    Text(preview.files.count > 1 ? "\(name) 等 \(preview.files.count) 个文件" : name)
                        .lineLimit(1).truncationMode(.middle).font(.system(size: 12)).foregroundStyle(Color.dim)
                }
                Spacer(minLength: 0)
                IconButton("xmark", work.busy != nil ? "收起" : work.result == nil ? "取消预览" : "关闭", action: close)
            }
            if let busy = work.busy {
                Spacer()
                ProgressView().controlSize(.small)
                Text(busy).lineLimit(2).foregroundStyle(Color.dim)
                Spacer()
                Button("停止") { work.cancel() }.disabled(!work.canCancel)
            } else if let result = work.result {
                Spacer()
                Image(systemName: "checkmark.circle.fill").font(.system(size: 42)).foregroundStyle(.green)
                Text("已导出").font(.headline)
                Label(result.lastPathComponent, systemImage: result.hasDirectoryPath ? "folder" : "doc")
                    .lineLimit(2).truncationMode(.middle).help(result.path)
                    .onDrag { work.resultProvider(result) }
                Text(work.error ?? work.hint ?? work.resultDetail).foregroundStyle(Color.dim)
                    .multilineTextAlignment(.center).lineLimit(3)
                Spacer()
                HStack(spacing: 14) {
                    Button("完成", action: close).buttonStyle(.plain)
                    Button(result.hasDirectoryPath ? "拷贝文件夹" : "拷贝文件") {
                        work.error = nil
                        work.copyResult()
                    }.buttonStyle(.plain).foregroundStyle(Color.linkInk)
                    Button("在访达中显示") {
                        NSWorkspace.shared.activateFileViewerSelecting([result])
                        close()
                    }.buttonStyle(FilledButton(height: 36))
                }
            } else {
                Group {
                    if let error = work.error {
                        message("exclamationmark.triangle", error)
                    } else if work.pages.isEmpty {
                        message("stop.circle", "已停止")
                    } else if preview.tool == .text, let sheet = work.current, let page = preview.page {
                        WheelTextPage(work: work, preview: preview, page: page).id(sheet.id)
                    } else if let page = preview.page {
                        VStack(spacing: 2) {
                            PreviewImage(request: page.request) { image in
                                Image(nsImage: image).resizable().scaledToFit()
                                    .shadow(color: .black.opacity(0.14), radius: 3, y: 1)
                            }.frame(maxWidth: .infinity, maxHeight: .infinity).padding([.horizontal, .top], 12)
                            HStack(spacing: 10) {
                                IconButton("chevron.left", "上一页") { work.turnPreview(by: -1) }
                                    .disabled(page.number == 0)
                                let source = !preview.tool.pdfOutput || [.compress, .crop].contains(preview.tool)
                                Text("\(source ? "原稿  " : "")\(page.number + 1) / \(page.total)")
                                    .monospacedDigit().foregroundStyle(Color.dim)
                                IconButton("chevron.right", "下一页") { work.turnPreview(by: 1) }
                                    .disabled(page.number + 1 == page.total)
                            }.padding(.bottom, 3)
                        }
                    } else {
                        VStack(spacing: 8) {
                            Image(systemName: "doc.on.doc").font(.largeTitle)
                            ForEach(preview.files.prefix(5).indices, id: \.self) { i in
                                Text(preview.files[i].lastPathComponent).lineLimit(1).truncationMode(.middle)
                            }
                            if preview.files.count > 5 { Text("共 \(preview.files.count) 份文件") }
                        }.padding()
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.deskBG, in: RoundedRectangle(cornerRadius: 12))
                if work.pages.isEmpty {
                    Button("关闭", action: close).buttonStyle(FilledButton(height: 36))
                } else {
                    let job = preview.readyJob
                    let ready = job != nil
                    if ready || preview.exportFailed {
                        destinations
                    } else {
                        Text(owner.wheelReady ? "在详细编辑中完成设置" : "请先结束主窗口的操作")
                            .foregroundStyle(Color.dim)
                    }
                    HStack(spacing: 10) {
                        if ready || preview.exportFailed {
                            Button(action: edit) {
                                Text("详细编辑").frame(maxWidth: .infinity, minHeight: 36)
                                    .background(Color.pale, in: RoundedRectangle(cornerRadius: 10))
                            }.buttonStyle(.plain).disabled(!owner.wheelReady)
                            if let job, !job.producesFolder {
                                Button("另存为…", action: saveAs).buttonStyle(.plain)
                                    .foregroundStyle(Color.linkInk)
                                    .help("选择文件名和保存位置")
                            }
                            Button {
                                if preview.exportFailed { work.error = nil }
                                owner.confirmWheel(preview)
                            } label: {
                                Text(ready ? "确认导出" : "重试导出").frame(maxWidth: .infinity)
                            }.buttonStyle(FilledButton(height: 36))
                        } else {
                            Button(action: edit) { Text("详细编辑").frame(maxWidth: .infinity) }
                                .buttonStyle(FilledButton(height: 36)).disabled(!owner.wheelReady)
                        }
                    }
                }
            }
        }
        .font(.system(size: 13)).foregroundStyle(Color.ink).tint(Color.linkInk)
        .padding(16).frame(width: Self.size.width, height: Self.size.height)
        .background(Color.paperBG, in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(Color.line))
    }

    private var destinations: some View {
        let desktop = URL.desktopDirectory.path
        let downloads = URL.downloadsDirectory.path
        let path = work.folderPath
        let custom = !path.isEmpty && path != desktop && path != downloads
        return HStack(spacing: 3) {
            Text("保存到").font(.system(size: 12)).foregroundStyle(Color.dim).padding(.trailing, 4)
            choice("原文件夹", selected: path.isEmpty) { preview.selectDestination("") }
            choice("桌面", selected: path == desktop) { preview.selectDestination(desktop) }
            choice("下载", selected: path == downloads) { preview.selectDestination(downloads) }
            choice(custom ? work.directoryTitle : "其他…", selected: custom, flexible: true, action: chooseFolder)
        }.help(work.directory.path)
    }

    private func choice(_ name: String, selected: Bool, flexible: Bool = false,
                        action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if flexible { Image(systemName: "folder") }
                Text(name).lineLimit(1).truncationMode(.middle)
            }
            .font(.system(size: 12, weight: selected ? .semibold : .regular))
            .foregroundStyle(selected ? Color.linkInk : Color.ink)
            .padding(.horizontal, 8).frame(maxWidth: flexible ? .infinity : nil, minHeight: 29)
            .background(selected ? Color.linkInk.opacity(0.12) : Color.pale, in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).fixedSize(horizontal: !flexible, vertical: true)
            .accessibilityLabel(flexible ? "选择其他保存位置，\(name)" : "保存到\(name)")
            .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func message(_ symbol: String, _ text: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: symbol).font(.title)
            Text(text).multilineTextAlignment(.center).lineLimit(8).help(text)
        }.padding().foregroundStyle(Color.dim)
    }
}

private final class WheelHostingView: NSHostingView<WheelCard> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

// Never make the editor key, or bring its windows forward, on a Finder drop.
@MainActor
final class WheelStatus: NSObject {
    private let desk: Desk
    private let openEditor: () -> Void
    private var item: NSStatusItem?
    private var panel: NSPanel?
    private var picker: NSSavePanel?
    private var outside: Any?
    private var local: Any?

    init(desk: Desk, openEditor: @escaping () -> Void) {
        self.desk = desk
        self.openEditor = openEditor
    }

    func update(_ mode: WheelMode) {
        let pending = desk.wheelPreview != nil
        if !pending && mode == .off {
            if let item { NSStatusBar.system.removeStatusItem(item) }
            item = nil
            return
        }
        if item == nil { item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength) }
        let icon = NSImage(systemSymbolName: pending ? "doc.text.magnifyingglass" : "circle.grid.cross",
                           accessibilityDescription: "File Toolkit")
        icon?.isTemplate = true
        item?.button?.image = icon
        item?.button?.toolTip = pending ? "File Toolkit · 查看预览" : "File Toolkit · 快捷盘"
        if pending {
            item?.menu = nil
            item?.button?.target = self
            item?.button?.action = #selector(toggle)
        } else {
            let menu = NSMenu()
            menu.addItem(withTitle: mode == .option ? "按住 ⌥ 拖动，松开预览" : "按住文件半秒再拖，松开预览", action: nil, keyEquivalent: "")
            menu.addItem(.separator())
            menu.addItem(withTitle: "打开 File Toolkit", action: #selector(open), keyEquivalent: "").target = self
            menu.addItem(withTitle: "退出", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
            item?.menu = menu
        }
    }

    @objc private func open() { openEditor() }
    @objc private func toggle() {
        if let picker { picker.orderFrontRegardless(); return }
        if panel != nil { hide() } else { show() }
    }
    func hide() {
        if let outside { NSEvent.removeMonitor(outside); self.outside = nil }
        if let local { NSEvent.removeMonitor(local); self.local = nil }
        panel?.orderOut(nil)
        panel?.contentView = nil
        panel = nil
    }
    private func finish(_ preview: WheelPreview, edit: Bool) {
        guard desk.wheelPreview === preview else { return }
        if edit {
            guard desk.editWheel(preview) else { return }
        } else {
            desk.discardWheel(preview)
        }
        hide()
        update(desk.wheelMode)
        if edit { openEditor() }
    }
    private func chooseFolder(_ preview: WheelPreview) {
        guard desk.wheelPreview === preview, preview.beginChoosingFolder() else { return }
        let dialog = NSOpenPanel()
        dialog.canChooseFiles = false
        dialog.canChooseDirectories = true
        dialog.allowsMultipleSelection = false
        dialog.directoryURL = preview.work.directory
        dialog.prompt = "保存到这里"
        present(dialog, preview: preview, finish: preview.finishChoosingFolder)
    }
    private func saveAs(_ preview: WheelPreview) {
        guard desk.wheelPreview === preview, let suggestion = preview.beginSaveAs() else { return }
        let dialog = NSSavePanel()
        dialog.isExtensionHidden = false
        if let type = UTType(filenameExtension: suggestion.pathExtension) { dialog.allowedContentTypes = [type] }
        dialog.directoryURL = suggestion.deletingLastPathComponent()
        dialog.nameFieldStringValue = suggestion.lastPathComponent
        dialog.prompt = "确认导出"
        present(dialog, preview: preview, finish: preview.finishSaveAs)
    }
    private func present(_ dialog: NSSavePanel, preview: WheelPreview, finish: @escaping (URL?) -> Void) {
        // The native chooser lives in another window. Suspend outside-click dismissal until it returns.
        hide()
        picker = dialog
        dialog.canCreateDirectories = true
        dialog.level = .floating
        dialog.begin { [weak self, weak dialog] response in
            finish(response == .OK ? dialog?.url : nil)
            self?.picker = nil
            if self?.desk.wheelPreview === preview { self?.show() }
        }
        dialog.orderFrontRegardless()
    }
    func show() {
        hide()
        guard let preview = desk.wheelPreview else { return }
        update(desk.wheelMode)
        let button = item?.button
        let anchor = button.flatMap { $0.window?.convertToScreen($0.convert($0.bounds, to: nil)) }
        let screens = NSScreen.screens
        guard let screen = screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main else { return }
        let area = screen.visibleFrame.insetBy(dx: 8, dy: 6)
        let size = WheelCard.size
        let center = anchor.flatMap { screen.frame.intersects($0) ? $0.midX : nil } ?? area.maxX
        let origin = CGPoint(x: max(area.minX, min(area.maxX - size.width, center - size.width / 2)),
                             y: area.maxY - size.height)
        let popup = NSPanel(contentRect: CGRect(origin: origin, size: size), styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        popup.isReleasedWhenClosed = false
        popup.isOpaque = false
        popup.backgroundColor = .clear
        popup.hasShadow = true
        popup.level = .popUpMenu
        popup.hidesOnDeactivate = false
        popup.becomesKeyOnlyIfNeeded = true
        popup.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        popup.animationBehavior = .none
        popup.contentView = WheelHostingView(rootView: WheelCard(owner: desk, work: preview.work, preview: preview,
            close: { [weak self] in self?.finish(preview, edit: false) },
            edit: { [weak self] in self?.finish(preview, edit: true) },
            chooseFolder: { [weak self] in self?.chooseFolder(preview) },
            saveAs: { [weak self] in self?.saveAs(preview) }))
        panel = popup
        popup.orderFrontRegardless()
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        outside = NSEvent.addGlobalMonitorForEvents(matching: clicks) { [weak self] _ in self?.hide() }
        local = NSEvent.addLocalMonitorForEvents(matching: clicks) { [weak self] event in
            if let self, event.window !== self.panel, event.window !== self.item?.button?.window { self.hide() }
            return event
        }
    }
}
