import AppKit
import Combine
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class WheelPreview {
    let work: Desk
    let files: [URL]
    private(set) var tool: Tool
    private var receipt: AnyCancellable?
    private enum Picker { case folder, file(ExportJob) }
    private var picker: Picker?
    var choosingDestination: Bool { picker != nil }
    private var attemptedExport = false
    private var groupingChoices: [Tool: Grouping] = [:]

    init(work: Desk, files: [URL], tool: Tool, remember: @escaping (URL) -> Void) {
        self.work = work
        self.files = files
        self.tool = Tool.resolved(tool, files: files)
        receipt = work.$result.compactMap { $0 }.sink(receiveValue: remember)
    }

    fileprivate var outputJob: ExportJob? {
        guard !choosingDestination, work.busy == nil, work.error == nil || exportFailed,
              work.result == nil, work.tool == tool,
              !work.pages.isEmpty, work.rowWork?.automatic != false else { return nil }
        let preset = work.presets[tool] != nil && !(tool == .organize && files.count == 1)
        guard preset || Tool.shouldRun(tool, files: files) else { return nil }
        return try? work.job()
    }

    var canConfirm: Bool {
        guard work.error == nil, let job = outputJob else { return false }
        let key = job.outputName
        return key.issue(work.outputNames[key]) == nil
    }
    var exportFailed: Bool { attemptedExport && work.error != nil }

    var sourceTitle: String {
        let current = work.current.map(work.original) ?? files.first
        var name = current?.lastPathComponent ?? ""
        if let engine = work.current?.wordEngine {
            name += engine == .microsoft ? " · Microsoft Word" : " · LibreOffice，请核对分页"
        }
        guard files.count > 1, let current, let position = files.firstIndex(of: current) else { return name }
        return "\(position + 1)/\(files.count)  \(name)"
    }

    var action: WheelAction {
        WheelAction(tool: tool, format: tool == .raster ? work.options.format : nil)
    }

    var groupings: [Grouping] {
        guard !choosingDestination, work.busy == nil, work.error == nil, work.result == nil,
              !tool.perPageOnly, !tool.readsOfficeDirectly, !tool.comparison,
              ![.split, .form, .codes, .outline, .officeFormat, .officeSlim, .highlights].contains(tool),
              work.sourceCount > 1, outputJob != nil else { return [] }
        return tool.composite || (work.pages.count == work.sourceCount && work.options.grouping != .perPage)
            ? [.together, .perSource] : [.together, .perSource, .perPage]
    }

    func groupingTitle(_ value: Grouping) -> String {
        switch value {
        case .together: return "合成一份"
        case .perSource: return "按文件 · \(work.sourceCount) 份"
        case .perPage: return "按页 · \(work.pages.count) 份"
        }
    }

    @discardableResult
    func selectGrouping(_ value: Grouping) -> Bool {
        guard groupings.contains(value) else { return false }
        groupingChoices[tool] = value
        work.options.grouping = value
        return true
    }

    // Only offer actions that can reuse the pages on screen. Office-only
    // sessions and long-image pagination have their own import process.
    var alternatives: [WheelAction] {
        guard !choosingDestination, work.busy == nil, work.error == nil, work.result == nil,
              work.tool == tool, !work.pages.isEmpty, !work.pages.contains(where: \.isOfficePlaceholder),
              !tool.readsOfficeDirectly, ![.officeFormat, .officeSlim].contains(tool),
              work.presets[tool]?.paginates != true else { return [] }
        let primary = Tool.resolved(.word, files: files)
        var items = [WheelAction(tool: primary), WheelAction(tool: .text),
                     WheelAction(tool: .raster, format: .jpg), WheelAction(tool: .raster, format: .png)]
        items += [Tool.docx, .xlsx, .pptx, .searchable, .compress, .split, .longImage].map { WheelAction(tool: $0) }
        return items.filter {
            $0 != action && $0.tool == Tool.resolved($0.tool, files: files) &&
                Tool.shouldRun($0.tool, files: files) && work.presets[$0.tool]?.paginates != true
        }
    }

    @discardableResult
    func selectAction(_ choice: WheelAction) -> Bool {
        guard alternatives.contains(choice) else { return false }
        attemptedExport = false
        work.hint = nil
        if choice.tool != tool {
            tool = choice.tool
            work.options = ExportOptions()
            work.changeTool(tool)
            work.presets[tool]?.apply(to: &work.options)
            if let grouping = groupingChoices[tool] { work.options.grouping = grouping }
        }
        if let format = choice.format { work.options.format = format }
        return true
    }

    func export() {
        guard canConfirm else { return }
        attemptedExport = true
        // A previous Save As approval never authorizes replacing a file on retry.
        work.quickSave()
    }

    func beginSaveAs() -> URL? {
        guard let job = outputJob, !job.producesFolder else { return nil }
        let name = job.outputName
        guard let proposed = try? name.resolved(work.outputNames[name]) else { return nil }
        picker = .file(job)
        return ExportJob.available(in: work.directory, name: proposed)
    }

    func finishSaveAs(_ file: URL?) {
        guard case .file(let job) = picker else { return }
        picker = nil
        guard let file else { return }
        attemptedExport = true
        work.error = nil
        work.outputNames[job.outputName] = file.deletingPathExtension().lastPathComponent
        work.folderPath = file.deletingLastPathComponent().path
        work.save(job, to: file)
    }

    // Import works in its own scratch directory. The destination can still
    // change until export starts, including while an Office file is opening.
    fileprivate var acceptsDestination: Bool {
        !choosingDestination && work.result == nil &&
            (work.busy == nil || (!attemptedExport && work.pages.isEmpty))
    }

    fileprivate var destination: URL {
        if work.folderPath.isEmpty, work.pages.isEmpty, let first = files.first,
           !first.path.hasPrefix(work.temp.path + "/") {
            return first.deletingLastPathComponent()
        }
        return work.directory
    }

    func selectDestination(_ path: String) {
        guard acceptsDestination else { return }
        applyDestination(path)
    }

    private func applyDestination(_ path: String) {
        work.folderPath = path
        if exportFailed { work.error = nil }
    }

    func beginChoosingFolder() -> Bool {
        guard acceptsDestination else { return false }
        picker = .folder
        return true
    }

    func finishChoosingFolder(_ folder: URL?) {
        guard case .folder = picker else { return }
        picker = nil
        // The picker blocked confirmation even if import finished meanwhile.
        if let folder { applyDestination(folder.path) }
    }

    struct PageText {
        let value: String
        fileprivate let sheet: Sheet
        fileprivate let forceOCR: Bool
        fileprivate let snapshot: InputSnapshot

        fileprivate func matches(_ current: Sheet?, force: Bool) -> Bool {
            guard let current else { return false }
            return forceOCR == force && sheet.id == current.id && sheet.source == current.source &&
                sheet.index == current.index && sheet.revision == current.revision &&
                sheet.convertedFrom?.0 == current.convertedFrom?.0 && sheet.convertedFrom?.1 == current.convertedFrom?.1 &&
                sheet.turns == current.turns && sheet.crop == current.crop && sheet.notes == current.notes &&
                sheet.correction == current.correction
        }
    }

    // This short history belongs only to the open card. Keep no annotation
    // payloads, user corrections or text from a page with no source revision.
    private var recentText: [PageText] = []

    // A large scan should cost one page of work to preview. Never touch the
    // clipboard until the user chooses Copy on the same page.
    func readPageText() async throws -> PageText {
        guard tool == .text, let sheet = work.current, work.busy == nil else { throw CancellationError() }
        let force = work.options.forceOCR
        let cached = recentText.first { $0.matches(sheet, force: force) }
        let task = Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            if let cached {
                try cached.snapshot.validate()
                return cached
            }
            let snapshot = try InputSnapshot([sheet])
            let value = try TextEngine.text([sheet], forceOCR: force)
            try Task.checkCancellation()
            try snapshot.validate()
            return PageText(value: value, sheet: sheet, forceOCR: force, snapshot: snapshot)
        }
        let text = try await withTaskCancellationHandler {
            try await task.value
        } onCancel: { task.cancel() }
        try Task.checkCancellation()
        guard tool == .text, text.matches(work.current, force: work.options.forceOCR) else {
            throw CancellationError()
        }
        if sheet.revision != nil, sheet.notes.isEmpty, sheet.correction == nil, text.value.utf8.count <= 128 * 1024 {
            recentText.removeAll { $0.sheet.id == sheet.id }
            recentText.insert(text, at: 0)
            if recentText.count > 16 { recentText.removeLast() }
        }
        return text
    }

    func copyPageText(_ text: PageText, to board: NSPasteboard = .general) throws {
        guard tool == .text, text.matches(work.current, force: work.options.forceOCR),
              work.busy == nil, work.result == nil else {
            throw DeskError("当前页面已改变。")
        }
        try text.snapshot.validate()
        board.clearContents()
        guard board.setString(text.value, forType: .string) else { throw DeskError("无法复制文字。") }
    }

    func copyAllText(to board: NSPasteboard = .general) {
        guard tool == .text, work.tool == tool, work.busy == nil, !choosingDestination,
              work.result == nil, work.error == nil else { return }
        // Supply known text only to this copy. Desk still checks every source
        // before and after reading, including pages served from this history.
        let pages = work.pages.map { sheet in
            var copy = sheet
            if let text = recentText.first(where: { $0.matches(sheet, force: work.options.forceOCR) }) {
                copy.correction = text.value
            }
            return copy
        }
        work.copyText(to: board, from: pages)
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

private struct WheelPageBar: View {
    @ObservedObject var work: Desk
    let page: PagedPreview
    var source = false
    @LocalState private var target: Int?
    @LocalState private var dragging = false

    var body: some View {
        if page.total > 1 {
            HStack(spacing: 8) {
                IconButton("chevron.left", "上一页") { work.turnPreview(by: -1) }
                    .disabled(page.number == 0)
                if page.total >= 6 {
                    // Keep the text view (and any pending OCR) alive until release.
                    Slider(value: Binding(
                        get: { Double(target ?? page.number + 1) },
                        set: { target = Int($0.rounded()) }
                    ), in: 1...Double(page.total), step: 1) { editing in
                        dragging = editing
                        if !editing { jump() }
                    }
                    .controlSize(.small).accessibilityLabel("定位页码")
                    .help("拖到目标页，松开跳转")
                    .onChange(of: target) { _, _ in if !dragging { jump() } }
                }
                let prefix = source ? "原稿  " : ""
                // Reserve the widest page number so the thumb never shifts at 9 → 10.
                ZStack(alignment: .trailing) {
                    Text("\(prefix)\(page.total) / \(page.total)").hidden()
                    Text("\(prefix)\(target ?? page.number + 1) / \(page.total)")
                }.monospacedDigit().foregroundStyle(Color.dim).fixedSize()
                IconButton("chevron.right", "下一页") { work.turnPreview(by: 1) }
                    .disabled(page.number + 1 == page.total)
            }
        } else if source {
            Text("原稿").font(.caption).foregroundStyle(Color.dim)
        }
    }

    private func jump() {
        guard let target else { return }
        self.target = nil
        if target != page.number + 1 { work.jumpTo(String(target)) }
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
                if page.total > 1 {
                    Button("复制全文") { preview.copyAllText() }
                }
            }
            if let hint = work.hint {
                Text(hint).font(.caption).foregroundStyle(Color.linkInk).lineLimit(1)
            }
            Group {
                if original {
                    PreviewImage(session: work.previews, request: page.request) { image in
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
            WheelPageBar(work: work, page: page)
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

    @ViewBuilder private var toolChoice: some View {
        let items = preview.alternatives
        if items.isEmpty {
            Text(preview.action.title).font(.system(size: 15, weight: .semibold))
        } else {
            Menu {
                ForEach(items.indices, id: \.self) { index in
                    let choice = items[index]
                    Button { preview.selectAction(choice) } label: {
                        Label(choice.title, systemImage: choice.symbol)
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    Text(preview.action.title).font(.system(size: 15, weight: .semibold))
                    Image(systemName: "chevron.down").font(.caption.bold()).foregroundStyle(Color.linkInk)
                }
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .help("直接更换工具，不用重新拖入")
        }
    }

    @ViewBuilder private var groupingChoice: some View {
        let modes = preview.groupings
        if !modes.isEmpty {
            Menu {
                ForEach(modes, id: \.self) { mode in
                    Button { preview.selectGrouping(mode) } label: {
                        if mode == work.options.grouping {
                            Label(preview.groupingTitle(mode), systemImage: "checkmark")
                        } else { Text(preview.groupingTitle(mode)) }
                    }
                }
            } label: {
                Text(preview.groupingTitle(work.options.grouping)).font(.system(size: 12)).lineLimit(1)
            }.menuStyle(.borderlessButton).fixedSize().help("选择合并或分别保存")
        } else if preview.tool.perPageOnly, work.pages.count > 1, work.busy == nil, work.result == nil {
            Text("\(work.pages.count) 份").font(.caption).foregroundStyle(Color.dim)
        }
    }

    var body: some View {
        VStack(spacing: 9) {
            HStack(spacing: 10) {
                Image(systemName: preview.tool.symbol).font(.system(size: 18, weight: .medium))
                    .foregroundStyle(Color.linkInk).frame(width: 38, height: 38)
                    .background(Color.linkInk.opacity(0.09), in: RoundedRectangle(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 5) {
                        toolChoice
                        Spacer(minLength: 0)
                        groupingChoice
                        if preview.tool != .text && work.busy == nil && work.result == nil && work.error == nil {
                            CopyPageImageButton(desk: work)
                        }
                        IconButton("xmark", work.busy != nil ? "收起" : work.result == nil ? "取消预览" : "关闭", action: close)
                    }
                    Text(preview.tool != .text && work.result == nil ? work.hint ?? preview.sourceTitle : preview.sourceTitle)
                        .lineLimit(1).truncationMode(.middle)
                        .font(.system(size: 12)).foregroundStyle(Color.dim).help(preview.sourceTitle)
                }
            }
            if let busy = work.busy {
                Spacer()
                ProgressView().controlSize(.small)
                Text(busy).lineLimit(2).foregroundStyle(Color.dim)
                Spacer()
                if preview.acceptsDestination { destinations }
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
                            PreviewImage(session: work.previews, request: page.request) { image in
                                Image(nsImage: image).resizable().scaledToFit()
                                    .shadow(color: .black.opacity(0.14), radius: 3, y: 1)
                            }.frame(maxWidth: .infinity, maxHeight: .infinity).padding([.horizontal, .top], 12)
                                .background {
                                    if page.total > 1 {
                                        PreviewScrollArea(desk: work).allowsHitTesting(false)
                                    }
                                }
                            let source = !preview.tool.pdfOutput || [.compress, .crop].contains(preview.tool)
                            WheelPageBar(work: work, page: page, source: source)
                                .padding(.horizontal, 10).padding(.bottom, 3)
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
                    HStack(spacing: 16) {
                        Button("关闭", action: close).buttonStyle(.plain)
                        Button { owner.retryWheel(preview) } label: {
                            Text("重新加载").frame(maxWidth: .infinity)
                        }.buttonStyle(FilledButton(height: 36))
                    }
                } else {
                    let job = preview.outputJob
                    let output = job?.outputName
                    let validation = ValidOutputName(names: work.outputNames, name: output)
                    if let output { OutputNameRow(names: work.outputNames, name: output) }
                    if job != nil {
                        destinations
                    } else {
                        Text(owner.wheelReady ? "在详细编辑中完成设置" : "请先结束主窗口的操作")
                            .foregroundStyle(Color.dim)
                    }
                    HStack(spacing: 10) {
                        if let job {
                            Button(action: edit) {
                                Text("详细编辑").frame(maxWidth: .infinity, minHeight: 36)
                                    .background(Color.pale, in: RoundedRectangle(cornerRadius: 10))
                            }.buttonStyle(.plain).disabled(!owner.wheelReady)
                            if !job.producesFolder {
                                Button("另存为…", action: saveAs).buttonStyle(.plain)
                                    .modifier(validation)
                                    .foregroundStyle(Color.linkInk)
                                    .help("选择文件名和保存位置")
                            }
                            Button {
                                if preview.exportFailed { work.error = nil }
                                owner.confirmWheel(preview)
                            } label: {
                                Text(preview.exportFailed ? "重试导出" : "确认导出").frame(maxWidth: .infinity)
                            }.buttonStyle(FilledButton(height: 36)).modifier(validation)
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
        let directory = preview.destination
        let recent = owner.recentFolders.filter { ![desktop, downloads, directory.path].contains($0.path) }
        return HStack(spacing: 3) {
            Text("保存到").font(.system(size: 12)).foregroundStyle(Color.dim).padding(.trailing, 4)
            if !preview.files.contains(where: { $0.path.hasPrefix(work.temp.path + "/") }) {
                choice("原文件夹", selected: path.isEmpty) { preview.selectDestination("") }
            }
            choice("桌面", selected: path == desktop) { preview.selectDestination(desktop) }
            choice("下载", selected: path == downloads) { preview.selectDestination(downloads) }
            choice(custom ? work.directoryTitle : "其他…", selected: custom, flexible: true, action: chooseFolder)
            if !recent.isEmpty {
                Menu {
                    RecentFolderChoices(desk: owner, folders: recent, select: preview.selectDestination)
                } label: {
                    Image(systemName: "clock.arrow.circlepath").frame(width: 22, height: 29)
                }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .accessibilityLabel("最近使用的保存位置").help("最近使用的保存位置")
            }
        }.help(directory.path)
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

// A borderless NSPanel otherwise draws the field editor and caret but
// refuses key events. The panel still only requests keys for a clicked field.
private final class WheelPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    // The application menu acts on the main editor. A nonactivating panel
    // must deliver editing commands to its own field editor instead.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.shift, .option, .control, .command])
        guard let editor = firstResponder as? NSTextView, editor.isFieldEditor,
              flags == .command || flags == [.command, .shift] else {
            return super.performKeyEquivalent(with: event)
        }
        let key = event.charactersIgnoringModifiers?.lowercased()
        if key == "z" {
            if flags.contains(.shift) { editor.undoManager?.redo() }
            else { editor.undoManager?.undo() }
            return true
        }
        guard flags == .command else { return super.performKeyEquivalent(with: event) }
        switch key {
        case "a": editor.selectAll(nil)
        case "x": editor.cut(nil)
        case "c": editor.copy(nil)
        case "v": editor.pasteAsPlainText(nil)
        default: return super.performKeyEquivalent(with: event)
        }
        return true
    }
}

// Never make the editor key, or bring its windows forward, on a Finder drop.
@MainActor
final class WheelStatus: NSObject {
    private let desk: Desk
    private let openEditor: () -> Void
    private var item: NSStatusItem?
    private var panel: NSPanel?
    private var picker: NSSavePanel?
    private var notice: NSPopover?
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
        if item == nil {
            item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            if let button = item?.button {
                let receiver = StatusDropView(desk: desk) { [weak self] in
                    DispatchQueue.main.async { self?.show() }
                }
                receiver.frame = button.bounds
                button.addSubview(receiver)
            }
        }
        let icon = NSImage(systemSymbolName: pending ? "doc.text.magnifyingglass" : "circle.grid.cross",
                           accessibilityDescription: "File Toolkit")
        icon?.isTemplate = true
        item?.button?.image = icon
        item?.button?.toolTip = pending ? "File Toolkit · 查看预览，右键打开菜单" : "File Toolkit · 拖入文件预览"
        item?.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        if pending {
            item?.menu = nil
            item?.button?.target = self
            item?.button?.action = #selector(toggle)
        } else {
            item?.button?.target = nil
            item?.button?.action = nil
            item?.menu = menu()
        }
    }

    private func menu() -> NSMenu {
        let menu = NSMenu()
        if desk.wheelPreview != nil {
            menu.addItem(withTitle: "查看当前预览", action: #selector(current), keyEquivalent: "").target = self
        } else {
            menu.addItem(withTitle: "将文件拖到此图标即可预览", action: nil, keyEquivalent: "")
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "选择文件…", action: #selector(chooseInput), keyEquivalent: "").target = self
        menu.addItem(withTitle: "粘贴并识别文字", action: #selector(pasteText), keyEquivalent: "").target = self
        menu.addItem(withTitle: "粘贴转 PDF", action: #selector(pastePDF), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "打开 File Toolkit", action: #selector(open), keyEquivalent: "").target = self
        menu.addItem(withTitle: "退出", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        return menu
    }
    @objc private func current() { show() }
    @objc private func chooseInput() {
        guard picker == nil, desk.wheelReady else { alert("请先完成当前任务。"); return }
        let previous = desk.wheelPreview
        let restore = panel != nil
        hide()
        let dialog = NSOpenPanel()
        picker = dialog
        dialog.title = "选择要预览的文件"
        dialog.prompt = "预览"
        dialog.canChooseDirectories = false
        dialog.allowsMultipleSelection = true
        dialog.allowedContentTypes = Tool.allExtensions.compactMap { UTType(filenameExtension: $0) }
        dialog.level = .floating
        dialog.begin { [weak self, weak dialog] response in
            guard let self else { return }
            self.picker = nil
            guard self.desk.wheelPreview === previous else { return }
            if response == .OK, let files = dialog?.urls {
                if self.desk.receiveStatusFiles(files) { self.show() }
                else { self.alert("无法预览，请选择 1 到 200 个本地文档或图片。") }
            } else if restore { self.show() }
        }
        dialog.orderFrontRegardless()
    }
    @objc private func open() { openEditor() }
    @objc private func pasteText() { paste(.text) }
    @objc private func pastePDF() { paste(.word) }
    private func paste(_ tool: Tool) {
        do {
            try desk.pastePreview(from: .general, tool: tool)
            show()
        } catch { alert(error.localizedDescription) }
    }
    private func alert(_ text: String) {
        guard let button = item?.button else { return }
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = NSHostingController(rootView: Text(text).padding(12))
        notice?.close()
        notice = popover
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak popover] in popover?.close() }
    }
    @objc private func toggle() {
        if let picker { picker.orderFrontRegardless(); return }
        if let button = item?.button, let event = NSApp.currentEvent,
           event.type == .rightMouseUp || event.modifierFlags.contains(.control) {
            menu().popUp(positioning: nil, at: button.bounds.origin, in: button)
            return
        }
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
        dialog.directoryURL = preview.destination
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
        let popup = WheelPanel(contentRect: CGRect(origin: origin, size: size), styleMask: [.borderless, .nonactivatingPanel],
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
