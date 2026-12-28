import AppKit
import Combine
import SwiftUI

@MainActor
final class WheelPreview {
    let work: Desk
    let files: [URL]
    let tool: Tool
    private var receipt: AnyCancellable?

    init(work: Desk, files: [URL], tool: Tool, remember: @escaping (URL) -> Void) {
        self.work = work
        self.files = files
        self.tool = Tool.resolved(tool, files: files)
        receipt = work.$result.compactMap { $0 }.sink(receiveValue: remember)
    }

    var canConfirm: Bool {
        guard work.busy == nil, work.error == nil, work.result == nil, work.tool == tool,
              !work.pages.isEmpty, work.rowWork?.automatic != false else { return false }
        let preset = work.presets[tool] != nil && !(tool == .organize && files.count == 1)
        return (preset || Tool.shouldRun(tool, files: files)) && (try? work.job()) != nil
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

struct WheelCard: View {
    static let size = CGSize(width: 352, height: 438)
    @ObservedObject var owner: Desk
    @ObservedObject var work: Desk
    let preview: WheelPreview
    let close: () -> Void
    let edit: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: preview.tool.symbol).font(.system(size: 18, weight: .medium))
                    .foregroundStyle(Color.linkInk).frame(width: 38, height: 38)
                    .background(Color.linkInk.opacity(0.09), in: RoundedRectangle(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 3) {
                    Text(preview.tool.title).font(.system(size: 15, weight: .semibold))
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
                Text(result.lastPathComponent).lineLimit(2).truncationMode(.middle)
                Text(work.resultDetail).foregroundStyle(Color.dim)
                Spacer()
                HStack(spacing: 16) {
                    Button("完成", action: close).buttonStyle(.plain)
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
                    let ready = preview.canConfirm
                    if ready {
                        Label("保存到 \(work.directoryTitle)", systemImage: "folder")
                            .lineLimit(1).truncationMode(.middle).foregroundStyle(Color.dim).help(work.directory.path)
                    } else {
                        Text(owner.wheelReady ? "在详细编辑中完成设置" : "请先结束主窗口的操作")
                            .foregroundStyle(Color.dim)
                    }
                    HStack(spacing: 10) {
                        if ready {
                            Button(action: edit) {
                                Text("详细编辑").frame(maxWidth: .infinity, minHeight: 36)
                                    .background(Color.pale, in: RoundedRectangle(cornerRadius: 10))
                            }.buttonStyle(.plain).disabled(!owner.wheelReady)
                            Button { owner.confirmWheel(preview) } label: {
                                Text("确认导出").frame(maxWidth: .infinity)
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
            menu.addItem(withTitle: "在访达拖起文件，指向工具松开预览", action: nil, keyEquivalent: "")
            menu.addItem(.separator())
            menu.addItem(withTitle: "打开 File Toolkit", action: #selector(open), keyEquivalent: "").target = self
            menu.addItem(withTitle: "退出", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
            item?.menu = menu
        }
    }

    @objc private func open() { openEditor() }
    @objc private func toggle() {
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
            edit: { [weak self] in self?.finish(preview, edit: true) }))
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
