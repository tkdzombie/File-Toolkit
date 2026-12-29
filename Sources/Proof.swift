import SwiftUI

struct Proof: Identifiable {
    let page: Sheet
    let recognized: String
    let tablesOnly:Bool
    let spreadsheet:Bool
    var area:CGRect?
    var previous:String? { tablesOnly ? page.tableCorrection : page.correction }
    var id: UUID { page.id }
}

@MainActor extension Desk {
    func adjacentProof(_ step: Int) -> Int? {
        guard step == -1 || step == 1,
              let order = try? PageSelection.parse(options.range,count:pages.count),
              let current = order.firstIndex(of:index),
              order.indices.contains(current+step) else { return nil }
        return order[current+step]
    }
    func applyProof(_ item:Proof, value:String, advance:Int) {
        guard proof?.id == item.id, current?.id == item.id, item.area == nil, proof?.area == nil else { return }
        // Accepting a scan commits exactly the proof the user saw. Repeating
        // OCR at export could otherwise change a confirmed result. Native CSV
        // cells retain their full values when an unedited preview is accepted.
        let preserveCells = !item.tablesOnly && item.page.table != nil && value == item.recognized
        setCorrection(preserveCells ? nil : value,id:item.id,tablesOnly:item.tablesOnly)
        pendingProof = adjacentProof(advance).map { pages[$0].id }
    }
    func openPendingProof() {
        guard let next = pendingProof else { return }
        pendingProof = nil
        guard busy == nil, proof == nil, let i = pages.firstIndex(where: { $0.id == next }) else { return }
        select(i)
        proofread()
    }
    func proofread() {
        guard busy == nil, proof == nil, let page = current else { return }
        let force = options.forceOCR
        let tables = (tool == .xlsx || tool == .csv) && options.worksheets.tablesOnly
        busy = "正在识别本页…"
        Task {
            defer { busy = nil }
            do {
                let words = try await background {
                    let stamp = try InputSnapshot([page])
                    var original = page
                    original.correction = nil
                    let rows = tables ? try await TableVision.read(original,forceOCR:force) : try TextEngine.rows(original, forceOCR: force)
                    try stamp.validate()
                    return rows.map { $0.joined(separator: "\t") }.joined(separator: "\n")
                }
                proof = Proof(page:page,recognized:words,tablesOnly:tables,spreadsheet:tool == .xlsx || tool == .csv)
            } catch is CancellationError { toast("已停止") }
            catch { self.error = error.localizedDescription }
        }
    }

    func setCorrection(_ value: String?, id: UUID,tablesOnly:Bool = false) {
        guard let index = pages.firstIndex(where: { $0.id == id }),
              (tablesOnly ? pages[index].tableCorrection : pages[index].correction) != value else { return }
        checkpoint()
        if tablesOnly { pages[index].tableCorrection = value }
        else { pages[index].correction = value }
    }
}

struct ProofEditor: View {
    @EnvironmentObject var desk: Desk
    @Environment(\.dismiss) var dismiss
    let proof: Proof
    @LocalState private var value: String
    @LocalState private var grid:Bool
    @LocalState private var copied = false
    @LocalState private var zoom: CGFloat = 1
    init(proof: Proof) {
        self.proof = proof
        _value = .init(initialValue: proof.previous ?? proof.recognized)
        _grid = .init(initialValue:proof.spreadsheet)
    }

    private func accept(_ step:Int = 0) {
        desk.applyProof(proof,value:value,advance:step)
        dismiss()
    }

    var body: some View {
        let draft = proof.spreadsheet && value.utf8.count < 1_000_000 ? GridDraft(value) : nil
        let showGrid = grid && draft?.editable == true
        VStack(spacing: 0) {
            HStack(spacing: 13) {
                Text(proof.area != nil ? (proof.tablesOnly ? "选区表格":"选区文字") :
                    (proof.tablesOnly ? "校对表格" : "校对文字")).font(.headline)
                Text("第 \(desk.index + 1) 页").foregroundStyle(Color.dim)
                Spacer()
                if draft?.editable == true {
                    Picker("校对视图",selection:$grid) {
                        Text("网格").tag(true)
                        Text("文本").tag(false)
                    }.pickerStyle(.segmented).labelsHidden().frame(width:123)
                }
                Button("恢复识别") { value = proof.recognized }.disabled(value == proof.recognized)
                Button(copied ? "已复制" : "复制") {
                    let board = NSPasteboard.general
                    board.clearContents()
                    copied = board.setString(value, forType: .string)
                }.disabled(value.isEmpty)
            }.padding(16).disabled(desk.busy != nil)
            Divider()
            HStack(spacing: 0) {
                GeometryReader { geo in
                    ScrollView([.horizontal, .vertical]) {
                        PreviewImage(session: desk.previews, request: RenderRequest(pages:[proof.page],pixels:2200)) { image in
                            Image(nsImage: image).resizable().scaledToFit()
                                .shadow(color: .black.opacity(0.07), radius: 7, y: 3)
                        }.padding(14).frame(width: geo.size.width * zoom, height: geo.size.height * zoom)
                    }
                }.background(Color.ink.opacity(0.055))
                Divider()
                if let draft,showGrid { ProofGrid(text:$value,draft:draft) }
                else { ProofText(value:$value) }
            }.disabled(desk.busy != nil).onChange(of:value) { _,_ in copied = false }
            Divider()
            if proof.area != nil, let issue = desk.areaIssue {
                Text(issue).font(.callout).foregroundStyle(.orange).lineLimit(2)
                    .frame(maxWidth:.infinity,alignment:.leading).padding(.horizontal,16).padding(.top,8)
            }
            HStack(spacing: 10) {
                IconButton("minus.magnifyingglass","缩小原图") { zoom = max(1, zoom - 0.5) }.disabled(zoom <= 1)
                IconButton("plus.magnifyingglass","放大原图") { zoom = min(4, zoom + 0.5) }.disabled(zoom >= 4)
                if let draft,showGrid {
                    Text("\(draft.rows.count) 行 · \(draft.width) 列").font(.callout).foregroundStyle(Color.dim)
                } else {
                    Text("Tab 分列 · 回车换行").font(.callout).foregroundStyle(Color.dim)
                }
                Spacer()
                if proof.area != nil {
                    if let status = desk.busy {
                        ProgressView().controlSize(.small)
                        Text(status).lineLimit(1)
                        Button("停止") { desk.cancel() }.disabled(!desk.canCancel)
                    } else {
                        Button("关闭") { dismiss() }.keyboardShortcut(.cancelAction)
                        Button(proof.spreadsheet ? "保存 Excel" : "保存 TXT") {
                            desk.saveAreaProof(proof,value:value)
                        }.buttonStyle(.borderedProminent).keyboardShortcut("s",modifiers:.command)
                            .disabled(value.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                            .help("保存到 \(desk.directory.path)")
                    }
                } else {
                    if desk.adjacentProof(-1) != nil {
                        Button("应用并返回上页") { accept(-1) }
                            .help("应用当前修改，按导出顺序校对上一页")
                            .keyboardShortcut(.leftArrow,modifiers:[.option,.command])
                    }
                    if let next = desk.adjacentProof(1) {
                        Button("应用并继续") { accept(1) }
                            .help("应用当前修改，校对第 \(next+1) 页 ⌘↩")
                            .keyboardShortcut(.return,modifiers:.command)
                    }
                    Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                    Button("应用") { accept() }.buttonStyle(.borderedProminent).keyboardShortcut("s", modifiers: .command)
                }
            }.padding(14)
        }.frame(width: 785, height: 512).background(Color.paperBG)
            .interactiveDismissDisabled(desk.busy != nil || value != (proof.previous ?? proof.recognized))
    }
}

/// Match the width of each tab to the cells on the current page. Keep a real
/// plain text editor so tabs survive copying, editing, undo and spreadsheet export.
struct ProofText: NSViewRepresentable {
    @Binding var value: String
    var flowing = false
    @Environment(\.isEnabled) private var enabled
    static var font: NSFont { .monospacedSystemFont(ofSize: 13.5, weight: .regular) }
    static func paragraph(_ value: String) -> NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        var widths = [CGFloat](repeating: 78, count: 12)
        for row in value.split(separator: "\n").prefix(250) where row.contains("\t") {
            let fields = row.split(separator: "\t", omittingEmptySubsequences: false)
            for (i, cell) in fields.dropLast().prefix(12).enumerated() {
                let width = (String(cell.prefix(22)) as NSString).size(withAttributes: [.font: font]).width
                widths[i] = max(widths[i], min(148, ceil(width) + 20))
            }
        }
        var x: CGFloat = 0
        style.tabStops = widths.map { width in
            x += width
            return NSTextTab(textAlignment: .left, location: x)
        }
        style.lineSpacing = 6
        style.defaultTabInterval = 85
        return style
    }
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: ProofText
        init(_ parent: ProofText) { self.parent = parent }
        func textDidChange(_ notification: Notification) {
            if let text = notification.object as? NSTextView { parent.value = text.string }
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeNSView(context: Context) -> NSScrollView {
        let view = NSTextView.scrollableTextView()
        view.drawsBackground = false
        guard let text = view.documentView as? NSTextView else { return view }
        text.isRichText = false
        text.drawsBackground = false
        text.isAutomaticTextReplacementEnabled = false
        text.isAutomaticQuoteSubstitutionEnabled = false
        text.isAutomaticDashSubstitutionEnabled = false
        text.isAutomaticSpellingCorrectionEnabled = false
        text.isContinuousSpellCheckingEnabled = false
        text.usesFindBar = true
        text.allowsUndo = true
        text.textContainerInset = flowing ? NSSize(width:8,height:10):NSSize(width:13,height:16)
        text.setAccessibilityLabel(flowing ? "段落文字":"本页文字")
        text.delegate = context.coordinator
        set(value, on: text)
        DispatchQueue.main.async { [weak text] in
            if let text { text.window?.makeFirstResponder(text) }
        }
        return view
    }
    func updateNSView(_ view: NSScrollView, context: Context) {
        context.coordinator.parent = self
        (view.documentView as? NSTextView)?.isEditable = enabled
        if let text = view.documentView as? NSTextView, !text.hasMarkedText(), text.string != value {
            set(value, on: text)
            text.undoManager?.removeAllActions(withTarget: text)
        }
    }
    private func set(_ value: String, on text: NSTextView) {
        let style = Self.paragraph(value)
        let attrs: [NSAttributedString.Key: Any] = [.font:flowing ? NSFont.systemFont(ofSize:16):Self.font,
                                                  .foregroundColor:NSColor.labelColor,.paragraphStyle:style]
        text.defaultParagraphStyle = style
        text.textStorage?.setAttributedString(NSAttributedString(string: value, attributes: attrs))
        text.typingAttributes = attrs
        text.setSelectedRange(.init(location: 0, length: 0))
    }
}
