import SwiftUI

// Keep the exact input order, including repeated paths, only when nothing
// from the request reached the editor. A retry must never append twice.
struct ImportRecovery: Identifiable, LocalizedError {
    let id = UUID()
    let files: [URL]
    let mode: Tool?
    let direct: Bool
    let sizing: LayoutOptions?
    let format: PictureFormat?
    let message: String
    var errorDescription: String? { message }
}

extension Desk {
    @discardableResult
    func retryImport(_ request: ImportRecovery, excluding skipped: IndexSet = []) -> Bool {
        guard busy == nil, failedImport?.id == request.id, error != nil else { return false }
        let selected = request.files.indices.compactMap { skipped.contains($0) ? nil : request.files[$0] }
        guard !selected.isEmpty else { return false }
        error = nil
        // Dropping a document from a batch changes the deliverable. Preview
        // the remaining pages even when automatic export is the default.
        load(selected, as: request.mode, direct: request.direct && skipped.isEmpty,
             sizing: request.sizing, rasterFormat: request.format)
        return true
    }
}

struct ImportRecoveryPanel: View {
    @EnvironmentObject var desk: Desk
    let request: ImportRecovery
    @LocalState private var skipped = IndexSet()
    private var count: Int { request.files.count - skipped.count }
    private var retryTitle: String {
        if !skipped.isEmpty { return desk.home ? "预览所选 \(count) 份" : "添加所选 \(count) 份" }
        return request.direct && Tool.shouldRun(request.mode, files: request.files) ? "重试并导出" : "重新加载"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("未能导入", systemImage: "exclamationmark.triangle")
                .font(.title3.bold())
            Text(request.message).lineLimit(4).help(request.message).textSelection(.enabled)
            if request.files.count > 1 {
                HStack {
                    Text("取消勾选可跳过文件").foregroundStyle(Color.dim)
                    Spacer()
                    Text("已选 \(count) / \(request.files.count)").monospacedDigit()
                    if !skipped.isEmpty { Button("全选") { skipped.removeAll() }.buttonStyle(.link) }
                }
                List(request.files.indices, id: \.self) { i in
                    let url = request.files[i]
                    HStack {
                        Toggle(isOn: Binding(get: { !skipped.contains(i) }, set: { included in
                            if included { skipped.remove(i) } else { skipped.insert(i) }
                        })) {
                            Text(url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                                .foregroundStyle(skipped.contains(i) ? Color.dim : Color.ink)
                        }.toggleStyle(.checkbox)
                        Spacer(minLength: 6)
                        Text(url.deletingLastPathComponent().lastPathComponent)
                            .lineLimit(1).truncationMode(.middle).font(.caption).foregroundStyle(Color.dim)
                            .frame(maxWidth: 120, alignment: .trailing)
                    }.help(url.path).padding(.vertical, 3)
                }.listStyle(.bordered).frame(height: CGFloat(min(request.files.count, 7)) * 32 + 12)
            }
            HStack {
                Button(desk.pending.isEmpty ? "取消" : "跳过本次") { desk.error = nil }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button(retryTitle) { desk.retryImport(request, excluding: skipped) }
                    .disabled(count == 0).keyboardShortcut(.defaultAction)
            }
        }.padding(22).frame(width: 488).interactiveDismissDisabled()
    }
}
