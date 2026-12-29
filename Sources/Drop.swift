import SwiftUI
import UniformTypeIdentifiers

enum FinderDrop {
    static func urls(_ providers:[NSItemProvider],timeout:Double = 30) async throws -> [URL] {
        let task = start(providers,timeout:timeout)
        return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
    }

    /// Ask for file references while the drop is active. Preserve the original
    /// index rather than the order in which providers call us back.
    static func start(_ providers:[NSItemProvider],timeout:Double = 30) -> Task<[URL],Error> {
        let count = providers.count
        let (stream, events) = AsyncThrowingStream<(Int,URL),Error>.makeStream()
        for (index,provider) in providers.enumerated() {
            provider.loadItem(forTypeIdentifier:UTType.fileURL.identifier,options:nil) { value,error in
                let url:URL?
                if let input = value as? URL { url = input }
                else if let data = value as? Data { url = URL(dataRepresentation:data,relativeTo:nil) }
                else if let text = value as? String { url = URL(string:text) }
                else { url = nil }
                guard let url,url.isFileURL, (url.host ?? "").isEmpty || url.host?.lowercased() == "localhost" else {
                    events.finish(throwing:error ?? DeskError("请从访达拖入本地文件。"))
                    return
                }
                events.yield((index,url))
            }
        }
        return Task {
            let timer = Task {
                try await Task.sleep(for:.seconds(timeout))
                events.finish(throwing:DeskError("等待文件时间过长，请重新拖入。"))
            }
            defer { timer.cancel(); events.finish() }
            if count == 0 { return [] }
            var result = [URL?](repeating:nil,count:count)
            var remaining = count
            for try await (index,url) in stream {
                try Task.checkCancellation()
                if result[index] == nil { remaining -= 1 }
                result[index] = url
                if remaining == 0 { return result.compactMap { $0 } }
            }
            throw CancellationError()
        }
    }
}

struct FileDropTarget: ViewModifier {
    @EnvironmentObject var desk: Desk
    let tool: Tool?
    @Binding var active: Bool
    func body(content: Content) -> some View {
        content.onDrop(of: [UTType.fileURL], isTargeted: $active) { providers in
            guard !providers.isEmpty, desk.canReceive else { return false }
            desk.receiveProviders(providers,as:tool)
            return true
        }
    }
}

extension Desk {
    // Derive these from this session's receipts. Listing a menu should never
    // touch every disk, network mount or cloud folder used earlier in the day.
    var recentFolders: [URL] {
        var seen = Set<String>()
        return recent.compactMap {
            let parent = $0.deletingLastPathComponent().standardizedFileURL
            return seen.insert(parent.path).inserted ? parent : nil
        }
    }

    func recentTitle(_ file: URL, among items: [URL]? = nil) -> String {
        let name = file.lastPathComponent
        let others = (items ?? recent).filter { $0.lastPathComponent == name && $0.path != file.path }
        guard !others.isEmpty else { return name }
        let parents = file.deletingLastPathComponent().pathComponents
        for count in 1...max(1, parents.count) {
            let suffix = parents.suffix(count)
            if !others.contains(where: { $0.deletingLastPathComponent().pathComponents.suffix(count) == suffix }) {
                return name + "  ·  " + NSString.path(withComponents: Array(suffix))
            }
        }
        return name + "  ·  " + file.deletingLastPathComponent().path
    }

    func revealRecent(_ file: URL) {
        Task {
            let available = await Task.detached(priority: .userInitiated) {
                FileManager.default.fileExists(atPath: file.path)
            }.value
            guard recent.contains(file) else { return }
            if available { NSWorkspace.shared.activateFileViewerSelecting([file]) }
            else { toast("文件已移动或位置暂不可用") }
        }
    }
}

struct RecentFolderChoices: View {
    let desk: Desk
    let folders: [URL]
    let select: (String) -> Void
    var body: some View {
        ForEach(folders, id: \.self) { folder in
            Button(desk.recentTitle(folder, among: folders)) { select(folder.path) }.help(folder.path)
        }
    }
}

struct DestinationPicker: View {
    @EnvironmentObject var desk: Desk
    var body: some View {
        Menu {
            Button { desk.folderPath = "" } label: {
                Label("原文件夹", systemImage: desk.folderPath.isEmpty ? "checkmark" : "folder")
            }
            Button("下载") { desk.folderPath = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0].path }
            Button("桌面") { desk.folderPath = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask)[0].path }
            let folders = desk.recentFolders.filter {
                ![URL.downloadsDirectory.path, URL.desktopDirectory.path, desk.folderPath].contains($0.path)
            }
            if !folders.isEmpty {
                Section("最近使用") {
                    RecentFolderChoices(desk: desk, folders: folders) { desk.folderPath = $0 }
                }
            }
            Divider()
            Button("其他位置…") { desk.selectFolder() }
        } label: {
            Label(desk.directoryTitle, systemImage: "folder").lineLimit(1).truncationMode(.middle)
        }.menuStyle(.borderlessButton).fixedSize(horizontal: false, vertical: true)
            .frame(width: 113).help(desk.folderPath.isEmpty ?
                (desk.tool == .sheetRows ? desk.directory.path:"默认另存到首个文件所在位置"):desk.folderPath)
    }
}

struct ResultBar: View {
    @EnvironmentObject var desk: Desk
    let file: URL
    var receiver: HomeDrop? = nil
    @LocalState private var offset: CGSize = .zero
    @LocalState private var source = ResultDragSource()
    var body: some View {
        HStack(spacing: 11) {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.paper(0x178967, 0x58C5A3)).font(.title3)
                .onDrag { desk.resultProvider(file) }
            let title = HStack(spacing:6) {
                Image(systemName:"line.3.horizontal").font(.caption).foregroundStyle(Color.dim)
                Text(file.lastPathComponent).lineLimit(1).truncationMode(.middle).fontWeight(.medium)
            }.contentShape(Rectangle())
                .help(file.path + (desk.quickResult && !desk.followups.isEmpty ?
                    "\n可拖出窗口或拖到下方工具继续处理 · ⌘C 拷贝文件" : "\n可拖出窗口 · ⌘C 拷贝文件"))
                .contextMenu {
                    Button(file.hasDirectoryPath ? "拷贝文件夹" : "拷贝文件") { desk.copyResult() }
                    Button("在访达中显示") { NSWorkspace.shared.activateFileViewerSelecting([file]) }
                }
            if let receiver,!desk.followups.isEmpty {
                title.background(ResultDragAnchor(source:source).allowsHitTesting(false))
                    .overlay {
                        if offset != .zero {
                            Image(systemName:"doc.fill").font(.title).foregroundStyle(Color.linkInk)
                                .shadow(radius:3).offset(offset).allowsHitTesting(false)
                        }
                    }.zIndex(1)
                    .gesture(DragGesture(minimumDistance:5,coordinateSpace:.named("dashboard"))
                        .onChanged { value in
                            if source.handoffIfNeeded(file, validate: { desk.canShareResult(file) }) {
                                offset = .zero
                                receiver.highlighted = nil
                                return
                            }
                            offset = value.translation
                            receiver.follow(value.location)
                            receiver.highlighted = receiver.tool(at:value.location)
                        }
                        .onEnded { value in
                            let local = offset != .zero
                            offset = .zero
                            receiver.highlighted = nil
                            if local,let selected = receiver.tool(at:value.location) { desk.continueWith(selected) }
                        })
            } else {
                title.onDrag { desk.resultProvider(file) }
            }
            Text(desk.resultDetail).foregroundStyle(Color.dim).font(.callout).fixedSize()
            Spacer()
            if desk.quickResult { Button("调整") { desk.adjustResult() } }
            if !desk.followups.isEmpty {
                Menu {
                    ForEach(desk.followups) { option in
                        Button { desk.continueWith(option) } label: { Label(option.title,systemImage:option.symbol) }
                    }
                } label: {
                    Label("继续处理",systemImage:"arrow.right.circle")
                }.menuStyle(.borderlessButton).fixedSize()
                    .help("以上一步导出的文件继续处理，保留已有结果")
            }
            if desk.areaOutput == .text || (desk.tool == .text && desk.areaOutput == nil && desk.area == nil) {
                Button("复制文字") { desk.copyText() }
            }
            Button("打开") { NSWorkspace.shared.open(file) }
            Button("访达") { NSWorkspace.shared.activateFileViewerSelecting([file]) }
            IconButton("xmark", "收起") { desk.dismissResult() }
        }.padding(.horizontal, 16).frame(height: 50)
    }
}

// All the home targets share one coordinate space and one hit-test for both
// hover and release. The card frames come from the current window layout.
struct TargetFrames: PreferenceKey {
    static let defaultValue: [Tool: CGRect] = [:]
    static func reduce(value: inout [Tool: CGRect], nextValue: () -> [Tool: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, current in current })
    }
}

struct GroupFrames: PreferenceKey {
    static let defaultValue: [ToolGroup: CGRect] = [:]
    static func reduce(value: inout [ToolGroup: CGRect], nextValue: () -> [ToolGroup: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, current in current })
    }
}

@MainActor
struct HomeDrop: DropDelegate {
    let desk: Desk
    let frames: [Tool: CGRect]
    @Binding var active: Bool
    @Binding var highlighted: Tool?
    var navigation: [ToolGroup: CGRect] = [:]
    func follow(_ point: CGPoint) {
        if let group = navigation.first(where: { $0.value.contains(point) })?.key, group != desk.group {
            desk.group = group
        }
    }
    func tool(at point: CGPoint) -> Tool? {
        frames.first(where: { $0.value.insetBy(dx: -2, dy: -2).contains(point) })?.key
    }
    func validateDrop(info: DropInfo) -> Bool {
        return desk.canReceive && info.hasItemsConforming(to: [UTType.fileURL])
    }
    func dropEntered(info: DropInfo) { active = true; highlighted = tool(at: info.location) }
    func dropUpdated(info: DropInfo) -> DropProposal? {
        follow(info.location)
        let target = tool(at: info.location)
        if highlighted != target { highlighted = target }
        return DropProposal(operation: .copy)
    }
    func dropExited(info: DropInfo) { active = false; highlighted = nil }
    func performDrop(info: DropInfo) -> Bool {
        active = false
        highlighted = nil
        guard !navigation.values.contains(where: { $0.contains(info.location) }) else { return false }
        let request = tool(at: info.location)
        let providers = info.itemProviders(for: [UTType.fileURL])
        guard !providers.isEmpty, desk.canReceive else { return false }
        if desk.isResultDrop(providers) {
            guard let request, desk.busy == nil else { return false }
            desk.continueWith(request)
            return true
        }
        desk.receiveProviders(providers,as:request)
        return true
    }
}
