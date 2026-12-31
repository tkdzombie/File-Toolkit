import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct Imported {
    var pages = [Sheet]()
    var originals = [URL: URL]()
    static func expand(_ entries: [URL], as target: Tool?) throws -> [URL] {
        let types = Set(target?.inputTypes ?? Tool.allExtensions)
        var result = [URL]()
        for item in entries {
            try Task.checkCancellation()
            guard item.isFileURL else { throw DeskError("请拖入本机文件。") }
            if try FileStamp(item)?.directory == true {
                let items = try FileManager.default.contentsOfDirectory(at: item, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles])
                let supported = try items.filter { url in
                    try Task.checkCancellation()
                    guard types.contains(url.pathExtension.lowercased()), !url.lastPathComponent.hasPrefix("~$") else { return false }
                    return try FileStamp(url)?.regular == true
                }.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
                guard !supported.isEmpty else { throw DeskError("“\(item.lastPathComponent)”中没有可用文件。只读取当前层，不包含子文件夹。") }
                result.append(contentsOf: supported)
            } else {
                guard types.contains(item.pathExtension.lowercased()) else {
                    throw DeskError("当前工具不支持“\(item.lastPathComponent)”。请检查文件类型。")
                }
                result.append(item)
            }
        }
        return result
    }
    static func read(_ files: [URL], in temp: URL, rawOffice:Bool=false,
                     wordEngine: WordPDFEngine = .libreOffice, update: (String) -> Void) throws -> Imported {
        var result = Imported()
        let fm = FileManager.default
        var staged = [Int: URL]()
        var prepared: [Int: FileStamp] = [:]
        var completed = false
        defer { if !completed { for file in staged.values { try? fm.removeItem(at: file) } } }
        for (n, file) in files.enumerated() {
            try Task.checkCancellation()
            guard file.isFileURL, Tool.allExtensions.contains(file.pathExtension.lowercased()),
                  try FileStamp(file)?.regular == true else {
                throw DeskError("无法导入“\(file.lastPathComponent)”。请选择 PDF、Office 文档或图片。")
            }
            let ext = file.pathExtension.lowercased()
            if rawOffice,OfficeParts.extensions.contains(ext) {
                guard result.originals[file]==nil else { continue }
                update("正在读取原件  \(n+1) / \(files.count)\n\(file.lastPathComponent)")
                let office=try officeOriginals([file])
                result.originals[file]=file
                result.pages+=office.pages
                continue
            }
            let word = Tool.documents.contains(ext)
            let label = word ? "正在转换" : "正在读取文件"
            if staged[n] == nil { update("\(label)  \(n+1) / \(files.count)\n\(file.lastPathComponent)") }
            var source = file
            var table: [[String]]?
            if word {
                try fm.createDirectory(at: temp, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                if Tool.office.contains(ext) && staged[n] == nil {
                    var jobs = [WordConverter.Conversion]()
                    for index in n..<min(n + 12, files.count) {
                        let document = files[index]
                        let kind=document.pathExtension.lowercased()
                        guard Tool.office.contains(kind),!(rawOffice && OfficeParts.extensions.contains(kind)) else { break }
                        let target = temp.appendingPathComponent(UUID().uuidString + ".pdf")
                        jobs.append(.init(source: document, target: target))
                        staged[index] = target
                        prepared[index] = try FileStamp(document)
                    }
                    if jobs.count > 1 { update("正在批量转换  \(n+1)–\(n+jobs.count) / \(files.count)") }
                    if jobs.contains(where:{ wordEngine.renderer(for:$0.source.pathExtension) == .microsoft }) {
                        update("正在用 Microsoft Word 导出 PDF…\n首次使用请允许 File Toolkit 控制 Word")
                    }
                    try WordConverter.convert(jobs,wordEngine:wordEngine)
                }
                source = staged[n] ?? temp.appendingPathComponent(UUID().uuidString + ".pdf")
                staged[n] = source
                if prepared[n] == nil { prepared[n] = try FileStamp(file) }
                if TextInput.types.contains(ext) { try TextInput.convert(file, to: source) }
                else if TextInput.delimited.contains(ext) {
                    let cells = try TextInput.table(file)
                    let preview = temp.appendingPathComponent(UUID().uuidString + ".xlsx")
                    defer { try? fm.removeItem(at: preview) }
                    try OfficeWriter.workbook([cells], to: preview)
                    try WordConverter.convert(preview, to: source)
                    table = cells
                }
            }
            result.originals[source] = file
            let revision = try FileStamp(source)
            var loaded = try autoreleasepool { try PDFEngine.load(source) }
            guard let revision, try revision.sameContents(as: FileStamp(source)) else { throw DeskError("读取时文件发生变化，请重新导入。") }
            if let original = prepared[n], try !original.sameContents(as: FileStamp(file)) {
                throw DeskError("原件在转换时发生变化，请重新导入。")
            }
            for i in loaded.indices {
                loaded[i].revision = revision
                loaded[i].sourcePageCount = loaded.count
                loaded[i].wordEngine = wordEngine.renderer(for:ext)
                if let stamp = prepared[n] { loaded[i].convertedFrom = (file, stamp) }
            }
            guard !loaded.isEmpty else { throw DeskError("“\(file.lastPathComponent)”没有可用的页面。") }
            loaded[0].table = table
            result.pages += loaded
        }
        completed = true
        return result
    }
}

@MainActor
final class Desk: ObservableObject {
    private let presetStore:UserDefaults
    @Published private(set) var presets: [Tool:DragPreset]
    @Published var wordEngine: WordPDFEngine {
        didSet { presetStore.set(wordEngine.rawValue, forKey:WordPDFEngine.key) }
    }
    init(presetStore: UserDefaults = .standard, wordEngine: WordPDFEngine = .libreOffice) {
        self.presetStore = presetStore
        self.wordEngine = wordEngine
        presets = DragPreset.fetch(from:presetStore)
    }
    func savePreset() {
        guard let tool, let value = DragPreset.capture(tool,options,paginate:pages.contains(where:\.isPaginatedPhoto)),
              let data = try? JSONEncoder().encode(value) else { return }
        presetStore.set(data,forKey:DragPreset.key(tool))
        presets[tool] = value
        toast(value.paginates ? "拖入长宽比 ≥ 2.4 的图片时自动分页" : "已记住「\(tool.title)」的拖入设置")
    }
    func clearPreset(_ tool: Tool) {
        presetStore.removeObject(forKey:DragPreset.key(tool))
        presets[tool] = nil
        toast("已清除拖入设置")
    }
    @Published var searchPresented = false
    @Published var find = PageSearch()
    @Published var focusSearch = UUID()
    @Published var focusJump = UUID()
    @Published var proof: Proof?
    @Published var area:CGRect?
    @Published var areaIssue:String?
    private(set) var areaOutput:Tool?
    private var partialResult=false
    var hasPendingEdits:Bool { !history.isEmpty && (result == nil || areaOutput != nil || partialResult) }
    var pendingProof: UUID?
    @Published var compressed: CompressionPreview?
    @Published var media:MediaSelection? {
        didSet { if result != nil && tool == .extract { result=nil } }
    }
    @Published var mediaIssue:String?
    @Published var mediaFocus:MediaCollection.Picture?
    @Published var mediaRequest=UUID()
    @Published var assemblyRequest=UUID()
    @Published var assemblyInfo:AssemblyInfo? {
        didSet { if result != nil && tool == .officeAssembly && oldValue != nil && oldValue?.selected != assemblyInfo?.selected { result=nil } }
    }
    @Published var assemblyIssue:String?
    @Published var rowWork:RowWorkspace?
    @Published var rowRequest=UUID()
    @Published var focusRowSearch=UUID()
    @Published var rowsIssue:String?
    var restoreRows:RowPlan?
    @Published var assemblyProof:AssemblyProof?
    var previousAssembly:AssemblyInfo?
    var previousMedia:MediaSelection.Saved?
    @Published var showOriginal = false
    @Published var review: TextComparison?
    @Published var form: FormDraft?
    @Published var content: ContentSession?
    @Published var editText: TextDraft?
    @Published var editPicture:PictureDraft?
    @Published var commentDraft:CommentDraft?
    @Published var importedDraft:ImportedDraft?
    @Published var deliveryDraft:DeliveryDraft?
    var exportOnDismiss = false
    var activeDraft:UUID? { editText?.id ?? editPicture?.id ?? commentDraft?.id ?? importedDraft?.id }
    @Published var showEditableBounds = false
    @Published var formProblem: String?
    @Published var codeMaker = false
    var formFilled: Bool { pages.first?.parentSource == nil && pages.first?.convertedFrom?.0.pathExtension.lowercased() == "pdf" }
    var chosenTool: (tool: Tool, sizing: LayoutOptions?, format: PictureFormat?)?
    @Published var group: ToolGroup = .common
    @Published var brush = NoteBrush()
    @Published var activeNote: UUID?
    @Published var excerptFocus:Excerpt?
    @Published var reviewIndex:ReviewIndex?
    private(set) var reviewPagesToken=UUID()
    @Published var adjustingScan = false
    @Published var maskBrush = MaskBrush()
    @Published private(set) var pinned = (UserDefaults.standard.stringArray(forKey: "pinned") ?? []).compactMap(Tool.init(rawValue:))
    func togglePin(_ item: Tool) {
        if pinned.contains(item) { pinned.removeAll { $0 == item } }
        else {
            pinned.insert(item, at: 0)
            pinned = Array(pinned.prefix(14))
            toast("已固定到常用")
        }
        UserDefaults.standard.set(pinned.map(\.rawValue), forKey: "pinned")
    }
    @Published var wheelMode = WheelMode(rawValue: UserDefaults.standard.string(forKey: "wheelMode") ?? "") ?? .pause {
        didSet { UserDefaults.standard.set(wheelMode.rawValue, forKey: "wheelMode") }
    }
    @Published var automatic = UserDefaults.standard.object(forKey: "automatic") as? Bool ?? true {
        didSet { UserDefaults.standard.set(automatic, forKey: "automatic") }
    }
    @Published private var savedFolder = UserDefaults.standard.string(forKey: "folderPath") ?? ""
    // nil uses the persistent preference. An empty string explicitly selects the source folder.
    @Published private var wheelFolder: String?
    private(set) var outputNames = OutputNames()
    var folderPath: String {
        get { wheelFolder ?? savedFolder }
        set {
            if wheelFolder != nil { wheelFolder = newValue }
            else {
                savedFolder = newValue
                UserDefaults.standard.set(newValue, forKey: "folderPath")
            }
        }
    }
    @Published var quickResult = false
    struct Request: Identifiable {
        enum Input { case files([URL]), providers(Task<[URL],Error>) }
        let id = UUID()
        var input: Input
        let mode: Tool?
        var summary: String {
            let action = mode?.title ?? "自动识别"
            guard case .files(let files) = input, let first = files.first else { return action + " · 正在接收…" }
            let count = files.count > 1 ? " 等 \(files.count) 份" : ""
            return "\(action) · \(first.lastPathComponent)\(count)"
        }
    }
    @Published private(set) var pending: [Request] = []
    @Published private(set) var recent: [URL] = []
    @Published private(set) var wheelPreview: WheelPreview?
    var wheelReady: Bool {
        home && canReceive && busy == nil && pending.isEmpty && window?.attachedSheet == nil
            && !hasPendingEdits && wheelPreview?.work.busy == nil && wheelPreview?.choosingDestination != true
    }
    @discardableResult
    func receiveWheel(_ files: [URL], tool: Tool, format: PictureFormat? = nil) -> Bool {
        let actions = WheelLayout.actions(for: files)
        guard wheelReady, actions.contains(where: { $0.tool == tool && (format == nil || $0.format == format) }) else { return false }
        let work = Desk(presetStore: presetStore, wordEngine: wordEngine)
        work.wheelFolder = savedFolder
        beginPreview(work, files: files, tool: tool, format: format)
        return true
    }
    func pastePreview(from board: NSPasteboard, tool: Tool) throws {
        guard wheelReady else { throw DeskError("请先完成当前任务，再粘贴。") }
        let input = try ClipboardInput(board)
        let work = Desk(presetStore: presetStore, wordEngine: wordEngine)
        do {
            let files = try input.materialize(in: work.temp)
            guard [.word, .text].contains(tool), !WheelLayout.actions(for: files).isEmpty else {
                throw DeskError("请复制文档、图片或 PDF。")
            }
            work.wheelFolder = savedFolder
            if case .image = input, savedFolder.isEmpty { work.wheelFolder = URL.downloadsDirectory.path }
            beginPreview(work, files: files, tool: tool)
        } catch {
            work.cleanup(deferRemoval: true)
            throw error
        }
    }
    private func beginPreview(_ work: Desk, files: [URL], tool: Tool, format: PictureFormat? = nil) {
        // The old preview owns a separate session. Keep recursive removal
        // out of Finder's synchronous drop callback.
        wheelPreview?.work.cleanup(deferRemoval: true)
        if let format { work.options.format = format }
        let preview = WheelPreview(work: work, files: files, tool: tool) { [weak self] in self?.remember($0) }
        wheelPreview = preview
        work.load(files, as: tool, direct: false, rasterFormat: format)
    }
    func discardWheel(_ preview: WheelPreview) {
        guard wheelPreview === preview, preview.work.busy == nil, !preview.choosingDestination else { return }
        wheelPreview = nil
        preview.work.cleanup()
    }
    func confirmWheel(_ preview: WheelPreview) {
        guard wheelPreview === preview, preview.canConfirm else { return }
        preview.export()
    }
    @discardableResult
    func retryWheel(_ preview: WheelPreview) -> Bool {
        let work = preview.work
        guard wheelPreview === preview, work.pages.isEmpty, work.busy == nil,
              !preview.choosingDestination, work.result == nil else { return false }
        work.error = nil
        work.hint = nil
        work.load(preview.files, as: preview.tool, direct: false, rasterFormat: preview.action.format)
        return true
    }
    func editWheel(_ preview: WheelPreview) -> Bool {
        let work = preview.work
        guard wheelPreview === preview, wheelReady, let tool = work.tool,
              !work.pages.isEmpty, work.result == nil else { return false }
        reset()
        // Transfer the converted document and its session together. Only the editor owns them now.
        temp = work.temp
        work.temp = Desk.newTemp()
        wheelFolder = work.wheelFolder
        outputNames = work.outputNames
        work.outputNames = OutputNames()
        originals = work.originals
        pages = work.pages
        selected = work.selected
        changeTool(tool)
        options = work.options
        rowWork = work.rowWork
        proofIndex = work.proofIndex
        wheelPreview = nil
        return true
    }
    var canReceive: Bool {
        proof == nil && pendingProof == nil && activeDraft == nil && review == nil && form == nil && mediaFocus==nil && assemblyProof==nil && !codeMaker && !searchPresented && !help && !confirmReset
            && deliveryDraft == nil && !exportOnDismiss && error == nil && (busy == nil || (directPending && automatic))
    }
    private var stopGeneration = 0
    func clearRecent() { recent = [] }
    func removePending(_ id: UUID) {
        guard let index = pending.firstIndex(where: { $0.id == id }) else { return }
        let removed = pending.remove(at: index)
        if case .providers(let task) = removed.input { task.cancel() }
    }
    func prioritize(_ id: UUID) {
        guard let index = pending.firstIndex(where: { $0.id == id }), index != 0 else { return }
        let next = pending.remove(at: index)
        pending.insert(next, at: 0)
    }
    func cancelAll() {
        for request in pending {
            if case let .providers(task) = request.input { task.cancel() }
        }
        pending.removeAll()
        stopGeneration &+= 1
        cancel()
    }
    func resumeQueue() {
        guard busy == nil, home, error == nil, !pending.isEmpty else { return }
        let request = pending.removeFirst()
        accept(request)
    }
    @Published var resultDetail = ""
    @Published var directPending = false
    var home: Bool { tool == nil || quickResult || directPending }
    @Published private(set) var canCancel = false
    private var cancelWorker: (() -> Void)?
    func cancel() {
        guard canCancel else { return }
        canCancel = false
        busy = "正在停止…"
        cancelWorker?()
    }
    func background<T>(publishes: Bool = false, _ operation: @escaping @Sendable () async throws -> T) async throws -> T {
        let worker = Task.detached(priority: .userInitiated) { try await operation() }
        canCancel = true
        cancelWorker = { worker.cancel() }
        defer { canCancel = false; cancelWorker = nil }
        let outcome = await worker.result
        // An uncooperative reader may finish between the last button press and
        // this actor resuming. For a real export, the point of no return is the
        // atomic rename, so report a successful publication even in that race.
        if !canCancel && !publishes { throw CancellationError() }
        return try outcome.get()
    }
    var directory: URL {
        if !folderPath.isEmpty { return URL(fileURLWithPath: folderPath, isDirectory: true) }
        if let chainParent { return chainParent }
        if tool == .sheetRows,let file=rowWork?.primary,!file.path.hasPrefix(temp.path+"/") {
            return file.deletingLastPathComponent()
        }
        if let first = pages.first {
            let file = original(first)
            if !file.path.hasPrefix(temp.path + "/") { return file.deletingLastPathComponent() }
        }
        return FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
    }
    var directoryTitle: String {
        if !folderPath.isEmpty { return directory.lastPathComponent }
        if let first = pages.first, original(first).path.hasPrefix(temp.path + "/") { return "下载" }
        return "原文件夹"
    }
    @Published var selection:TextSpan?
    @Published var tool: Tool? {
        didSet {
            if tool != oldValue { clearSelection(); excerptFocus=nil }
            if oldValue == .highlights && tool != oldValue { reviewIndex=nil }
            if oldValue == .extract && tool != oldValue { clearMedia() }
            if oldValue == .officeAssembly && tool != oldValue { clearAssembly(); previousAssembly=nil }
            if oldValue == .sheetRows && tool != oldValue { clearRows() }
        }
    }
    @Published var overview = false { didSet { if overview { clearSelection() } } }
    @Published var proofIndex: Int?
    @Published var pages = [Sheet]() {
        didSet {
            clearSelection()
            if excerptFocus != nil { excerptFocus=nil }
            reviewPagesToken=UUID()
            if tool == .extract { clearMedia() }
            if tool == .officeAssembly { clearAssembly() }
            if tool == .sheetRows { clearRows() }
            if reviewIndex != nil { reviewIndex=nil }
            if compressed != nil { compressed = nil }
            if find.searched { find.clear() }
            if proofIndex != nil { proofIndex = nil }
        }
    }
    @Published var selected: UUID? {
        didSet {
            if selected != oldValue { clearSelection(); excerptFocus=nil }
            if proofIndex != nil { proofIndex = nil }
        }
    }
    @Published var options = ExportOptions() {
        didSet {
            if compressed != nil && options != oldValue { compressed = nil }
            if proofIndex != nil && options != oldValue { proofIndex = nil }
            if options != oldValue, result != nil { result = nil }
            if options.range != oldValue.range, find.searched { find.clear() }
            if tool == .extract && options.range != oldValue.range { clearMedia() }
            if tool == .officeAssembly && (options.assembly.layout != oldValue.assembly.layout || options.range != oldValue.range) { clearAssembly() }
            if tool == .sheetRows && options.range != oldValue.range { clearRows() }
        }
    }
    @Published var busy: String?
    @Published var failedImport: ImportRecovery?
    @Published var error: String? {
        didSet { if error == nil, failedImport != nil { failedImport = nil } }
    }
    private(set) var published: ExportReceipt?
    var receipt: ExportReceipt? {
        guard let published, !published.suggestions.isEmpty else { return nil }
        return published
    }
    private var chainParent: URL?
    @Published private var resultHidden = false
    @Published var result: URL? {
        didSet {
            if resultHidden { resultHidden = false }
            if result == nil { published = nil; areaOutput = nil; partialResult=false }
        }
    }
    var visibleResult: URL? { resultHidden ? nil : result }
    func dismissResult() {
        guard busy == nil, result != nil else { return }
        if quickResult { reset(); resumeQueue() }
        else { resultHidden = true }
    }
    @Published var help = false
    @Published var confirmReset = false
    @Published var history = [Snapshot]()
    @Published var future = [Snapshot]()
    var rangeAnchor: UUID?
    @Published var zoom: CGFloat = 1
    @Published var hint: String?
    private(set) var originals = [URL: URL]()
    private var cropEdit: (id: UUID, time: Date)?
    private(set) var temp = Desk.newTemp()
    private var hintID = UUID()
    weak var window: NSWindow?
    struct Snapshot {
        let pages: [Sheet]
        let selected: UUID?
        let range: String
        let anchor: UUID?
        var rows:RowPlan?=nil
        var rowIdentity:UUID?=nil
    }
    private static func newTemp() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("FileToolkit-session-" + UUID().uuidString, isDirectory: true)
    }
    private(set) var previews = PreviewSession()
    @Published var copyingPage: Task<Void, Never>?
    func cleanup(deferRemoval: Bool = false) {
        copyingPage?.cancel()
        copyingPage = nil
        previews = PreviewSession()
        compressed = nil
        clearMedia()
        assemblyProof = nil
        let directory = temp
        if deferRemoval {
            DispatchQueue.global(qos: .utility).async { try? FileManager.default.removeItem(at: directory) }
        } else {
            try? FileManager.default.removeItem(at: directory)
        }
    }
    var index: Int { pages.firstIndex { $0.id == selected } ?? 0 }
    var current: Sheet? { pages.isEmpty ? nil : pages[index] }
    var hasImages: Bool { pages.contains(where: \.isPicture) }
    var hasWord: Bool { pages.contains { Tool.documents.contains(original($0).pathExtension.lowercased()) } }
    func original(_ page: Sheet) -> URL { originals[page.fileGroup] ?? page.fileGroup }
    var sourceCount: Int { Set(pages.map(\.fileGroup)).count }
    var modes: [Tool] {
        let photographic = (hasImages || pages.contains(where:\.isPaginatedPhoto)) && !hasWord
        return Tool.allCases.filter { $0 != (photographic ? .word : .photo) }
    }
    func requestHome() {
        guard busy == nil, tool != nil else { return }
        if hasPendingEdits { confirmReset = true }
        else { reset(); resumeQueue() }
    }
    func reset() {
        overview = false
        if failedImport != nil { error = nil }
        wheelFolder = nil
        outputNames = OutputNames()
        cleanup()
        temp = Desk.newTemp()
        quickResult = false
        chainParent = nil
        resultDetail = ""
        tool = nil
        pendingProof = nil
        proof = nil
        deliveryDraft = nil
        exportOnDismiss = false
        review = nil
        form = nil
        content = nil
        editText = nil
        editPicture = nil
        commentDraft = nil
        importedDraft = nil
        formProblem = nil
        find = PageSearch()
        brush = NoteBrush()
        adjustingScan = false
        activeNote = nil
        options = ExportOptions()
        pages = []
        selected = nil
        history = []
        future = []
        rangeAnchor = nil
        cropEdit = nil
        originals = [:]
        result = nil
        zoom = 1
        hint = nil
    }
    func changeTool(_ value: Tool) {
        if value == tool { return }
        overview = false
        if tool?.readsOfficeDirectly==true && !value.readsOfficeDirectly {
            if pages.contains(where:\.isOfficePlaceholder) { renderForTool(value); return }
            // Redo may contain placeholders from an undone file addition.
            if future.contains(where:{ $0.pages.contains(where:\.isOfficePlaceholder) }) { future=[] }
        }
        content = nil
        editText = nil
        editPicture = nil
        commentDraft = nil
        importedDraft = nil
        compressed = nil
        proofIndex = nil
        if tool == .find { find.clear() }
        if tool == .officeAssembly { options.assembly=AssemblyOptions() }
        if tool == .highlights { options.excerpts.credit=false }
        if tool == .protect { options.password = ""; options.confirmation = "" }
        if options.delivery.active && !value.supportsDelivery {
            options.delivery = PDFDelivery()
            options.password = ""
            options.confirmation = ""
            toast("已退出 PDF 导出选项")
        }
        if value == .redact { brush.kind = .cover; activeNote = nil }
        else if value == .annotate && brush.kind == .cover { brush.kind = .text; activeNote = nil }
        tool = value
        adjustingScan = false
        maskBrush = MaskBrush()
        result = nil
        zoom = 1
        cropEdit = nil
        let separate = [.word, .docx, .xlsx, .pptx, .compress, .mark, .protect, .clean, .csv, .markdown, .html, .rtf].contains(value)
        options.grouping = separate && !pages.allSatisfy(\.isPicture) ? .perSource : .together
        if value == .longImage { options.pixels = 1800 }
    }
    func quickAction(_ action:Tool) {
        guard !home, busy == nil, [.edit,.layout,.mark,.protect].contains(action) else { return }
        let grouping = options.grouping
        changeTool(action)
        options.grouping = grouping
    }
    func sizePages(_ sizing:LayoutOptions? = nil) {
        guard !home, busy == nil else { return }
        quickAction(.layout)
        if let sizing { options.layout = sizing }
        else if options.layout.pattern != .fit { options.layout = LayoutOptions(pattern:.fit,margin:0) }
    }
    func toast(_ text: String) {
        hint = text
        let id = UUID()
        hintID = id
        Task {
            try? await Task.sleep(for: .seconds(2.5))
            if hintID == id { hint = nil }
        }
    }
    func chooseFiles(for mode: Tool? = nil, sizing: LayoutOptions? = nil, rasterFormat: PictureFormat? = nil) {
        guard busy == nil, let window else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.title = sizing != nil ? "调整纸张" : (rasterFormat.map { "转 \($0.rawValue)" } ?? mode?.title ?? "添加文档或图片")
        panel.prompt = home ? "打开" : "添加"
        let types = (mode ?? (home ? nil : tool))?.inputTypes ?? Tool.allExtensions
        panel.allowedContentTypes = [.folder] + types.compactMap { UTType(filenameExtension: $0) }
        panel.beginSheetModal(for: window) { [weak self] response in
            if response == .OK { self?.load(panel.urls, as: mode, sizing: sizing, rasterFormat: rasterFormat) }
        }
    }
    func receive(_ files: [URL], as mode: Tool? = nil) {
        guard !files.isEmpty, canReceive else { return }
        accept(Request(input:.files(files),mode:mode))
    }
    func receiveProviders(_ providers:[NSItemProvider],as mode:Tool?) {
        guard !providers.isEmpty,canReceive else { return }
        accept(Request(input:.providers(FinderDrop.start(providers)),mode:mode))
    }
    private func accept(_ request:Request) {
        if busy != nil {
            pending.append(request)
            if case .providers(let loader) = request.input {
                let id = request.id
                Task { [weak self] in
                    guard let files = try? await loader.value, let self,
                          let index = self.pending.firstIndex(where: { $0.id == id }) else { return }
                    self.pending[index].input = .files(files)
                }
            }
            return
        }
        let run = automatic && home
        switch request.input {
        case .files(let files):
            load(files,as:request.mode,direct:run)
        case .providers(let loader):
            directPending = run
            busy = "正在接收文件…"
            canCancel = true
            cancelWorker = { loader.cancel() }
            Task {
                let outcome = await loader.result
                let stopped = !canCancel || loader.isCancelled
                cancelWorker = nil
                canCancel = false
                busy = nil
                directPending = false
                if stopped { toast("已停止"); resumeQueue(); return }
                switch outcome {
                case .success(let files): load(files,as:request.mode,direct:run)
                case .failure(let problem): error = problem.localizedDescription
                }
            }
        }
    }

    func load(_ urls: [URL], as mode: Tool? = nil, direct: Bool = false,
              continuation:ExportReceipt? = nil, pasteRoot: URL? = nil,sizing:LayoutOptions? = nil, rasterFormat: PictureFormat? = nil) {
        guard busy == nil, !urls.isEmpty else { return }
        let replacing = quickResult || continuation != nil
        let session = pasteRoot ?? (replacing ? Desk.newTemp() : temp)
        let stage = session.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let starting = tool == nil || replacing
        let target = starting ? mode : tool
        let engine = wordEngine
        if target == .sheetRows && !starting && !options.range.isEmpty {
            error="请清除选页后再添加表格。"
            return
        }
        let knownFiles=target?.readsOfficeDirectly==true && !starting ? Set(pages.map(original)) : []
        let rowPages=target == .sheetRows && !starting ? pages:[]
        let rowOrigins=target == .sheetRows && !starting ? originals:[:]
        let rowPlan=target == .sheetRows && !starting ? rowWork?.plan:nil
        let canUseOriginals = direct && starting
        let generation = stopGeneration
        directPending = direct && starting
        busy = "正在准备文件…"
        let update: @Sendable (String) -> Void = { [weak self] text in
            Task { @MainActor [weak self] in if self?.busy != nil && self?.canCancel == true { self?.busy = text } }
        }
        Task {
            var adopted = false
            defer {
                if !adopted {
                    try? FileManager.default.removeItem(at: replacing ? session : stage)
                    if !replacing, pasteRoot != nil, let pasted = urls.first,
                       pasted.deletingLastPathComponent().standardizedFileURL == session.standardizedFileURL {
                        try? FileManager.default.removeItem(at:pasted)
                    }
                }
                busy = nil
                directPending = false
                resumeQueue()
            }
            do {
                guard generation == stopGeneration else { throw CancellationError() }
                let (imported, files, preparedRows) = try await background { () throws -> (Imported,[URL],RowWorkspace?) in
                    var attempted = urls
                    do {
                        try continuation?.validate()
                        let files = try Imported.expand(urls, as: target).filter { !knownFiles.contains($0) }
                        guard !files.isEmpty else { throw DeskError("这些文件已经在列表里。") }
                        attempted = files
                        if target == .sheetRows {
                            update("正在读取表格…")
                            let imported=try Imported.rowOriginals(files)
                            let task=ExportJob(pages:rowPages+imported.pages,tool:.sheetRows,options:ExportOptions(),
                                               originals:rowOrigins.merging(imported.originals) { _,new in new })
                            let work=try RowWorkspace(task,restoring:rowPlan)
                            try continuation?.validate()
                            try Task.checkCancellation()
                            return (imported,files,work)
                        }
                        if target == .officeAssembly { try OfficeAssembly.validateTypes(Array(knownFiles)+files) }
                        let action = Tool.resolved(target,files:files)
                        let fastOffice = canUseOriginals && action == .officeSlim
                        let imported = try fastOffice ? Imported.officeOriginals(files) :
                            Imported.read(files, in:stage,rawOffice:target?.readsOfficeDirectly==true,
                                          wordEngine:action.pdfOutput ? engine : .libreOffice,update:update)
                        try continuation?.validate()
                        try Task.checkCancellation()
                        return (imported, files,nil)
                    } catch {
                        try? FileManager.default.removeItem(at:stage)
                        if !(error is CancellationError), continuation == nil, pasteRoot == nil {
                            throw ImportRecovery(files: attempted, mode: target, direct: direct && starting,
                                                 sizing: sizing, format: rasterFormat, message: error.localizedDescription)
                        }
                        throw error
                    }
                }
                let requested = Tool.resolved(target, files: files)
                guard generation == stopGeneration else { throw CancellationError() }
                if replacing {
                    reset()
                    temp = session
                    if let folder = continuation?.target, folder.hasDirectoryPath {
                        chainParent = folder.deletingLastPathComponent()
                    }
                }
                adopted = true
                let prior = !starting && tool == .extract && options.range.isEmpty ? media?.saved : nil
                if !starting { checkpoint(); options.range = "" }
                originals.merge(imported.originals) { _, new in new }
                pages.append(contentsOf: imported.pages)
                previousMedia=prior
                selected = imported.pages.first?.id
                if starting {
                    changeTool(requested)
                    if requested == .layout, let sizing { options.layout = sizing }
                    else if let preset = presets[requested] {
                        preset.apply(to:&options)
                        if preset.paginates && hasImages { try await expandPhotos(automatic:true) }
                    }
                    if requested == .raster {
                        if let rasterFormat { options.format = rasterFormat }
                        else if target == nil && files.allSatisfy({ $0.pathExtension.lowercased() == "svg" }) {
                            options.format = .jpg
                        }
                    }
                }
                zoom = 1
                result = nil
                if let preparedRows {
                    rowRequest=UUID()
                    rowWork=preparedRows
                    if !preparedRows.automatic { return }
                }
                let saved = presets[requested] != nil && !(requested == .organize && files.count == 1)
                if direct && starting && (saved || Tool.shouldRun(target, files: files)) {
                    if requested.pdfOutput && imported.pages.contains(where:{ $0.wordEngine == .libreOffice }) {
                        toast("LibreOffice 排版可能与 Word 不同，请核对分页后按 ⌘S 保存")
                        return
                    }
                    let task = try job()
                    let url = try task.automaticDestination(in: directory)
                    try await run(task, to: url, replace: false)
                    quickResult = true
                }
            } catch is CancellationError {
                if direct && starting && adopted { reset() }
                toast("已停止")
            } catch {
                if canUseOriginals && adopted && tool == .officeSlim && pages.first?.isPDF==false { reset() }
                if !adopted { failedImport = error as? ImportRecovery }
                self.error = error.localizedDescription
            }
        }
    }
    func checkpoint() {
        if history.count >= 30 { history.removeFirst() }
        history.append(snapshot)
        future.removeAll()
        cropEdit = nil
        result = nil
    }
    private var snapshot: Snapshot {
        Snapshot(pages:pages,selected:selected,range:options.range,anchor:rangeAnchor,rows:rowWork?.plan,
                 rowIdentity:rowWork?.identity)
    }
    func undo() {
        guard busy == nil, let state = history.popLast() else { return }
        future.append(snapshot)
        restore(state)
    }
    func redo() {
        guard busy == nil, let state = future.popLast() else { return }
        history.append(snapshot)
        restore(state)
    }
    private func restore(_ state: Snapshot) {
        if tool == .sheetRows,let saved=state.rows,var work=rowWork,state.rowIdentity==work.identity {
            work.plan=saved
            work.plan.values=false
            work.report=nil
            work.issue=nil
            result=nil
            rowWork=work
            rowRequest=UUID()
            return
        }
        pages = state.pages
        selected = state.selected
        options.range = state.range
        rangeAnchor = state.anchor
        if tool == .sheetRows { restoreRows=state.rows }
        if let tool, !modes.contains(tool) { changeTool(.organize) }
        cropEdit = nil
        result = nil
    }
    func select(_ i: Int) {
        guard pages.indices.contains(i) else { return }
        selected = pages[i].id
        cropEdit = nil
    }
    func move(_ id: UUID, to target: Int) {
        guard busy == nil, let i = pages.firstIndex(where: { $0.id == id }),
              pages.indices.contains(target), i != target else { return }
        checkpoint()
        let page = pages.remove(at: i)
        pages.insert(page, at: target)
        selected = page.id
        clearRange()
    }
    func moveSource(_ id: UUID, by direction: Int) {
        guard busy == nil, let page = pages.first(where: { $0.id == id }) else { return }
        var order = [URL](), seen = Set<URL>()
        for item in pages where seen.insert(item.fileGroup).inserted { order.append(item.fileGroup) }
        guard let start = order.firstIndex(of: page.fileGroup), order.indices.contains(start + direction) else { return }
        checkpoint()
        let groups = Dictionary(grouping: pages, by: \.fileGroup)
        order.swapAt(start, start + direction)
        pages = order.flatMap { groups[$0] ?? [] }
        selected = id
        clearRange()
    }
    func delete(_ id: UUID, wholeFile: Bool = false) {
        guard busy == nil, let i = pages.firstIndex(where: { $0.id == id }) else { return }
        let source = pages[i].fileGroup
        if pages.count == 1 || (wholeFile && sourceCount == 1) { requestHome(); return }
        checkpoint()
        pages.removeAll { wholeFile ? $0.fileGroup == source : $0.id == id }
        select(min(i, pages.count - 1))
        clearRange()
        if let tool, !modes.contains(tool) { changeTool(.organize) }
    }
    func rotate(_ id: UUID, steps: Int = 1) {
        guard busy == nil, let i = pages.firstIndex(where: { $0.id == id }) else { return }
        checkpoint()
        for _ in 0..<steps { pages[i].rotateClockwise() }
        selected = id
    }
    func setCrop(_ box: CGRect, for id: UUID) {
        guard let i = pages.firstIndex(where: { $0.id == id }), pages[i].crop != box else { return }
        if let edit = cropEdit, edit.id == id, Date().timeIntervalSince(edit.time) <= 0.45 {
            result = nil
        } else { checkpoint() }
        cropEdit = (id, Date())
        pages[i].crop = box
    }
    enum CropGroup { case all, selection, alternating, parity }
    func cropAll(_ group:CropGroup = .all) {
        guard busy == nil, let box = current?.crop else { return }
        let currentIndex = index
        let chosen = explicitRange
        let mirrored = CGRect(x:max(0,1-box.maxX),y:box.minY,width:box.width,height:box.height)
        var updated = pages
        var count = 0
        for i in updated.indices {
            let same = (i-currentIndex).isMultiple(of:2)
            if group == .selection && !chosen.contains(i) || group == .parity && !same { continue }
            let value = group == .alternating && !same ? mirrored : box
            if updated[i].crop != value { updated[i].crop = value; count += 1 }
        }
        guard count > 0 else { toast("选框已一致"); return }
        checkpoint()
        pages = updated
        toast("已同步 \(count) 页")
    }
    func job(editingDelivery:Bool = false,preparingImages:Bool=false) throws -> ExportJob {
        if tool == .protect, let problem = options.passwordIssue { throw DeskError(problem) }
        if tool == .mark, let issue=options.mark.numberIssue { throw DeskError(issue) }
        if tool == .compress && !options.compressionValid { throw DeskError("文件上限应为 1 到 1000000 KB。") }
        if tool == .slice && !options.slice.valid { throw DeskError("请分成至少两格。") }
        if tool == .layout, let problem = options.layout.problem { throw DeskError(problem) }
        if tool == .resize && !options.photo.valid { throw DeskError("请检查图片尺寸和体积上限。") }
        let indices = try PageSelection.parse(options.range, count: pages.count)
        if tool == .redact && !indices.contains(where: { pages[$0].hasVisibleCover }) {
            throw DeskError("请先框选要遮盖的区域，并确保所在页已包含在导出范围内。")
        }
        var job = ExportJob(pages: indices.map { pages[$0] }, tool: tool ?? .organize, options: options, originals: originals)
        if !editingDelivery, let problem = job.deliveryIssue { throw DeskError(problem) }
        if job.tool == .compress || job.tool == .officeSlim { job.compressed = compressed }
        if job.tool == .split { _ = try job.splitGroups() }
        if job.tool == .officeFormat { try job.validateOffice() }
        if job.tool == .officeSlim { try job.validateSlim() }
        if job.tool == .sheetRows {
            guard let rowWork else { throw DeskError(rowsIssue ?? "正在读取表格，请稍候。") }
            job.rowExport=try RowExport(rowWork)
        }
        if job.tool == .officeAssembly {
            _=try job.assemblySources()
            if job.splitsOffice {
                guard let info=assemblyInfo else { throw DeskError(assemblyIssue ?? "正在读取拆分列表，请稍候。") }
                guard !info.selected.isEmpty else { throw DeskError("请至少勾选一份文件。") }
                if let message=info.issue(freeze:options.assembly.freeze) { throw DeskError(message) }
                job.assembly=info
            }
        }
        if job.tool == .extract,!preparingImages {
            guard let media else { throw DeskError(mediaIssue ?? "正在提取图片，请稍候。") }
            guard !media.included.isEmpty else { throw DeskError("请至少选一张图片。") }
            job.media=media
        }
        if job.tool == .outline { _ = try job.chapterEntries(job.pages) }
        if job.tool == .form && !formFilled && !options.flatten {
            throw DeskError("请先填写表单，或选择固定字段。")
        }
        if job.tool == .form && (!FormDraft.complete(job.pages) || pages.count != job.pages.count) {
            throw DeskError("请先在完整的单份 PDF 上填表，再进行其他编辑。")
        }
        if job.tool.comparison && job.comparisonSides == nil { throw DeskError("请导入两份文件，或在同一份文件里选两页。") }
        if job.tool == .mark && options.mark.skipCover && !job.groups.contains(where:{ $0.count > 1 }) {
            throw DeskError("每份输出都只有一页，请关闭“跳过封面”。")
        }
        return job
    }
    func chooseOutput() {
        guard busy == nil, !pages.isEmpty, let window else { return }
        window.makeFirstResponder(nil)
        do {
            let job = try area == nil ? job():areaJob(.raster)
            let groups = job.groups
            if job.producesFolder {
                let panel = NSOpenPanel()
                panel.canChooseDirectories = true
                panel.canChooseFiles = false
                panel.canCreateDirectories = true
                if job.sizedParts { panel.message = "将新建文件夹，每份不超过 \(job.options.splitLimitKB) KB。" }
                else if let parts=job.assembly { panel.message="将在所选位置新建文件夹，保存 \(parts.selected.count) 个文件。" }
                else if let rows=job.rowExport { panel.message="将在所选位置新建文件夹，保存 \(rows.report.sheets.count) 个工作簿。" }
                else { panel.message = job.tool == .extract ? "将在所选位置新建文件夹保存图片。" : "将在所选位置新建文件夹，保存 \(groups.count) 个文件。" }
                panel.prompt = "导出到这里"
                panel.beginSheetModal(for: window) { [weak self] response in
                    if response == .OK, let url = panel.url { self?.save(job, to: url) }
                }
            } else if let batch = groups.first {
                let panel = NSSavePanel()
                panel.canCreateDirectories = true
                panel.isExtensionHidden = false
                panel.allowedContentTypes = [UTType(filenameExtension: job.suffix) ?? .pdf]
                panel.directoryURL=directory
                let key = job.outputName
                let title = (try? key.resolved(outputNames[key])) ?? job.name(batch,number:0)
                panel.nameFieldStringValue=ExportJob.available(in:directory,name:title).lastPathComponent
                panel.prompt = "导出"
                panel.beginSheetModal(for: window) { [weak self] response in
                    if response == .OK, let url = panel.url { self?.save(job, to: url) }
                }
            }
        } catch is CancellationError { toast("已停止") } catch { self.error = error.localizedDescription }
    }
    func acceptForm(_ updated: [Sheet], original:URL) {
        guard let first = updated.first, !pages.isEmpty else { return }
        let position = min(index,updated.count-1)
        checkpoint()
        originals[first.source] = original
        pages = updated
        selected = pages[position].id
        options.range = ""
        rangeAnchor = nil
    }
    func selectFolder() {
        guard let window else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = directory
        panel.prompt = "设为保存位置"
        panel.beginSheetModal(for: window) { [weak self] response in
            if response == .OK, let folder = panel.url { self?.folderPath = folder.path }
        }
    }
    func quickSave() {
        guard busy == nil, !home, deliveryDraft == nil, !exportOnDismiss else { return }
        window?.makeFirstResponder(nil)
        if area == nil && tool?.supportsDelivery == true && options.delivery.secure && !options.validPassword {
            openDelivery(enabling:.protect)
            return
        }
        do {
            let task = try area == nil ? job():areaJob(.raster)
            let target = try task.automaticDestination(in: directory, named: customName(for: task))
            save(task, to: target, replace: false)
        } catch is CancellationError { toast("已停止") } catch { self.error = error.localizedDescription }
    }
    private func customName(for job: ExportJob) throws -> String? {
        guard !outputNames.isEmpty else { return nil }
        let key = job.outputName
        guard let draft = outputNames[key] else { return nil }
        return try key.resolved(draft)
    }
    private func exportSelection(_ job: ExportJob, to url: URL, replace: Bool) throws -> ExportSelection {
        let folder = job.producesFolder
        // A session is removed on reset or preview dismissal. Resolve aliases
        // in the parent path, even when the output file does not exist yet.
        let parent = (folder ? url : url.deletingLastPathComponent()).resolvingSymlinksInPath()
        let session = temp.resolvingSymlinksInPath().pathComponents
        guard !parent.pathComponents.starts(with: session) else {
            throw DeskError("这个临时文件夹会自动清理。请选择其他保存位置。")
        }
        return try ExportSelection(url, folder: folder, replace: replace,
                                   folderName: folder ? customName(for: job) : nil)
    }
    func save(_ job: ExportJob, to url: URL, replace: Bool = true) {
        guard busy == nil else { return }
        result = nil
        let selection: ExportSelection
        do { selection = try exportSelection(job, to: url, replace: replace) }
        catch { self.error = error.localizedDescription; return }
        busy = "正在生成文件…"
        Task {
            defer { busy = nil }
            do { try await run(job, to: selection) }
            catch is CancellationError { toast("已停止") } catch { self.error = error.localizedDescription }
        }
    }
    func run(_ job: ExportJob, to url: URL, replace: Bool) async throws {
        let selection = try exportSelection(job, to: url, replace: replace)
        try await run(job, to: selection)
    }
    private func run(_ job: ExportJob, to selection: ExportSelection) async throws {
        busy = job.tool.title + "…"
        let update: @Sendable (Int, Int) -> Void = { [weak self] i, count in
            Task { @MainActor [weak self] in
                if self?.busy != nil && self?.canCancel == true { self?.busy = job.tool.title + (count > 1 ? "  \(i) / \(count)" : "…") }
            }
        }
        let (file, detail, next) = try await background(publishes:true) {
            var names = [String]()
            let prepared = try await job.preparingTables(progress:update)
            let target = try prepared.execute(to: selection, ordered:{ names = $0 }, progress: update)
            let count = target.hasDirectoryPath ? names.count : 1
            let bytes = ExportJob.bytes(target)
            let format: (Int64) -> String = { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) }
            var info = target.hasDirectoryPath ? "\(count) 个文件" : format(bytes)
            if job.tool == .word, let engine = job.pages.first?.wordEngine,
               job.pages.allSatisfy({ $0.wordEngine == engine }) {
                info = "\(engine.rawValue) · \(job.pages.count) 页 · " + info
            }
            if let rows=job.rowExport { info="\(rows.report.count) 行 · "+info }
            if job.tool == .compress, count == 1 {
                let old = job.inputBytes
                info = old == bytes ? "已是较小版本" : "\(format(old)) → \(format(bytes))"
            }
            if job.tool == .officeSlim {
                let old=job.bySource.compactMap(\.first).reduce(Int64(0)) { $0+ExportJob.bytes(job.original($1)) }
                let new=target.hasDirectoryPath ? names.reduce(Int64(0)) { $0+ExportJob.bytes(target.appendingPathComponent($1)) } : bytes
                let sizes=old == new ? "已是较小版本" : "\(format(old)) → \(format(new))"
                info=count>1 ? "\(count) 份 · "+sizes : sizes
            }
            let next = ExportReceipt(output:target,names:names,tool:job.tool,transferOnly:job.protectsOutput)
            return (target, info, next)
        }
        if job.protectsOutput { options.password = ""; options.confirmation = "" }
        if job.tool == .highlights { options.excerpts.credit=false }
        resultDetail = detail
        areaOutput = job.areaPageNumber == nil ? nil : job.tool
        partialResult = job.tool == .highlights || job.tool == .extract ||
            (!history.isEmpty && Set(job.pages.map(\.id)) != Set(pages.map(\.id)))
        published = next
        result = file
        remember(file)
    }
    private func remember(_ file: URL) {
        recent = [file] + recent.filter { $0 != file }.prefix(11)
    }
    func copyText(to board: NSPasteboard = .general, from previewPages: [Sheet]? = nil) {
        guard busy == nil, !pages.isEmpty else { return }
        let before = board.changeCount
        if let file = result, file.pathExtension == "txt", quickResult || areaOutput == .text {
            guard let published, published.target == file else {
                error = "未能核对导出结果，请在访达中检查。"
                return
            }
            busy = "正在读取文字…"
            error = nil
            hint = nil
            Task {
                defer { busy = nil }
                do {
                    let value = try await background {
                        try published.validate()
                        let text = try String(contentsOf: file, encoding: .utf8)
                        try published.validate()
                        return text
                    }
                    guard self.published?.dragTag == published.dragTag, result == file else { return }
                    copy(value, to: board, ifUnchanged: before)
                } catch is CancellationError { toast("已停止") }
                catch { self.error = error.localizedDescription }
            }
            return
        }
        guard area == nil else { return }
        busy = "识别文字…"
        hint = nil
        let update: @Sendable (Int, Int) -> Void = { [weak self] number, count in
            Task { @MainActor [weak self] in
                if count > 1, self?.busy?.hasPrefix("识别文字") == true, self?.canCancel == true {
                    self?.busy = "识别文字  \(number) / \(count)"
                }
            }
        }
        Task {
            defer { busy = nil }
            do {
                let sheets = try previewPages ?? job().pages
                let force = options.forceOCR
                let value = try await background {
                    let snapshot = try InputSnapshot(sheets)
                    let text = try TextEngine.text(sheets, forceOCR: force, progress: update)
                    try snapshot.validate()
                    return text
                }
                copy(value, to: board, ifUnchanged: before)
            } catch is CancellationError { toast("已停止") } catch { self.error = error.localizedDescription }
        }
    }
    private func copy(_ value: String, to board: NSPasteboard, ifUnchanged before: Int) {
        guard !value.isEmpty else { error = "未识别到文字。"; return }
        guard board.changeCount == before else { toast("剪贴板已更新，未覆盖新内容"); return }
        board.clearContents()
        guard board.setString(value, forType: .string) else { error = "无法复制文字。"; return }
        toast("已复制 \(value.count) 个字符")
    }
    func pasteFiles() {
        guard busy == nil, canReceive else { return }
        let pasteRoot = quickResult ? Desk.newTemp() : temp
        do {
            let input = try ClipboardInput(.general)
            if case .files(let files) = input { receive(files); return }
            let items = try input.materialize(in: pasteRoot)
            load(items, direct:automatic && home, pasteRoot:pasteRoot)
        } catch {
            if quickResult { try? FileManager.default.removeItem(at: pasteRoot) }
            toast(error.localizedDescription)
        }
    }
}

extension Desk {
    // Office originals are single file references in the image gallery. Only
    // render them when entering page tools. Keep edits to existing PDF pages,
    // and translate undo history too so it can never revive a placeholder.
    fileprivate func renderForTool(_ value:Tool) {
        guard busy==nil else { return }
        let pending=pages.filter(\.isOfficePlaceholder)
        let engine: WordPDFEngine = value.pdfOutput ? wordEngine : .libreOffice
        let root=temp.appendingPathComponent(UUID().uuidString,isDirectory:true)
        let generation=stopGeneration
        busy="正在生成文档预览…"
        Task {
            var adopted=false
            defer {
                if !adopted { try? FileManager.default.removeItem(at:root) }
                busy=nil
                resumeQueue()
            }
            do {
                guard generation==stopGeneration else { throw CancellationError() }
                let imported=try await background {
                    let snapshot=try InputSnapshot(pending)
                    let files=try Imported.read(pending.map(\.source),in:root,wordEngine:engine) { _ in }
                    try snapshot.validate()
                    try Task.checkCancellation()
                    return files
                }
                guard tool?.readsOfficeDirectly==true,generation==stopGeneration else { throw CancellationError() }
                let byFile=Dictionary(grouping:imported.pages) { imported.originals[$0.source] ?? $0.source }
                var replacements=[UUID:[Sheet]]()
                for item in pending {
                    guard let rendered=byFile[item.source],!rendered.isEmpty else {
                        throw DeskError("无法生成“\(item.source.lastPathComponent)”的预览。")
                    }
                    replacements[item.id]=rendered
                }
                func expanded(_ state:Snapshot) -> Snapshot? {
                    guard state.pages.allSatisfy({ !$0.isOfficePlaceholder || replacements[$0.id] != nil }) else { return nil }
                    func map(_ id:UUID?) -> UUID? { id.flatMap { replacements[$0]?.first?.id ?? $0 } }
                    return Snapshot(pages:state.pages.flatMap { replacements[$0.id] ?? [$0] },
                                    selected:map(state.selected),range:state.range,anchor:map(state.anchor))
                }
                guard let current=expanded(snapshot) else { throw CancellationError() }
                originals.merge(imported.originals) { _,new in new }
                for item in pending { originals.removeValue(forKey:item.source) }
                history=history.compactMap(expanded)
                future=future.compactMap(expanded)
                pages=current.pages
                selected=current.selected
                rangeAnchor=current.anchor
                options.range=""
                adopted=true
                changeTool(value)
            } catch is CancellationError { toast("已停止") }
            catch { self.error=error.localizedDescription }
        }
    }
}
