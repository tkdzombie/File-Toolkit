import SwiftUI
import UniformTypeIdentifiers

struct CodeReaderControls: View {
    @EnvironmentObject var desk: Desk
    let page: Sheet
    @LocalState private var results: [CodeEngine.Token]?
    @LocalState private var failure: String?
    @LocalState private var copied: UUID?
    var body: some View {
        VStack(alignment:.leading,spacing:14) {
            HStack {
                Text("本页").fontWeight(.semibold)
                Spacer()
                Button("生成条码…") { desk.codeMaker = true }.buttonStyle(.link)
            }
            if let failure { Text(failure).foregroundStyle(Color.dim) }
            else if let results {
                if results.isEmpty { Text("未识别到条码").font(.callout).foregroundStyle(Color.dim) }
                ForEach(results) { code in
                    VStack(alignment:.leading,spacing:5) {
                        HStack {
                            Text(code.kind).font(.caption).foregroundStyle(Color.dim)
                            Spacer()
                            IconButton(copied == code.id ? "checkmark" : "doc.on.doc","复制识别内容") {
                                let board = NSPasteboard.general
                                board.clearContents()
                                if board.setString(code.value,forType:.string) { copied = code.id }
                            }
                        }
                        Text(verbatim:code.value).font(.callout).textSelection(.enabled).lineLimit(5)
                            .fixedSize(horizontal:false,vertical:true)
                    }.padding(10).background(Color.pale,in:RoundedRectangle(cornerRadius:10))
                }
            } else { ProgressView().controlSize(.small) }
            Text("CSV 包含文件名、页码和内容。").font(.caption).foregroundStyle(Color.dim)
        }
        .task(id:RenderRequest(pages:[page])) {
            results = nil; failure = nil; copied = nil
            do {
                try await Task.sleep(for:.milliseconds(150))
                let copy = page
                let result = try await Task.detached {
                    let inputs = try InputSnapshot([copy])
                    let records = try CodeEngine.read(copy)
                    try inputs.validate()
                    return records
                }.value
                try Task.checkCancellation()
                results = result
            } catch { if !Task.isCancelled { failure = error.localizedDescription } }
        }
    }
}

struct CodeMaker: View {
    @EnvironmentObject var desk: Desk
    @Environment(\.dismiss) private var dismiss
    @LocalState private var value = ""
    @LocalState private var kind = CodeKind.qr
    @LocalState private var rendered: CodeEngine.Generated?
    @LocalState private var problem: String?
    @LocalState private var copied = false
    @FocusState private var focused: Bool
    private struct Content: Equatable { let value:String; let kind:CodeKind }
    @LocalState private var confirmed: Content?
    private var content: Content { .init(value:value,kind:kind) }
    private var result: CodeEngine.Generated? { confirmed == content ? rendered : nil }
    var body: some View {
        VStack(alignment:.leading,spacing:16) {
            HStack {
                Text("生成条码").font(.headline)
                Spacer()
                Picker("类型",selection:$kind) {
                    ForEach(CodeKind.allCases,id:\.self) { Text($0.rawValue).tag($0) }
                }.labelsHidden().pickerStyle(.segmented).frame(width:208)
            }
            TextField(kind == .qr ? "文字或网址" : "英文或数字",text:$value,axis:.vertical)
                .lineLimit(1...4).focused($focused).textFieldStyle(.roundedBorder).controlSize(.large)
            ZStack {
                RoundedRectangle(cornerRadius:12).fill(Color.pale)
                if let code = result, let image = NSImage(data:code.png) {
                    Image(nsImage:image).resizable().interpolation(.none).scaledToFit().padding(12)
                } else if let problem { Text(problem).foregroundStyle(Color.dim).padding() }
                else if value.isEmpty { Image(systemName:kind == .qr ? "qrcode" : "barcode").font(.system(size:42)).foregroundStyle(Color.dim) }
                else { ProgressView() }
            }.frame(height:210)
            HStack {
                Button("关闭") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button(copied ? "已复制" : "复制") {
                    guard let code = result else { return }
                    let board = NSPasteboard.general
                    board.clearContents()
                    copied = board.setData(code.png,forType:.png)
                }.disabled(result == nil)
                Button("保存 PNG…") { save() }.disabled(result == nil)
                if !desk.home {
                    Button("插入页面") {
                        guard let code = result else { return }
                        desk.changeTool(.annotate)
                        desk.brush.kind = .stamp
                        desk.brush.image = code.png
                        desk.brush.aspect = code.ratio
                        dismiss()
                        desk.toast("点击或拖动放置条码")
                    }.buttonStyle(.borderedProminent).disabled(result == nil)
                }
            }
            if let problem, result != nil { Text(problem).font(.callout).foregroundStyle(Color.dim) }
        }.padding(22).frame(width:464).background(Color.paperBG)
            .onAppear { focused = true }
            .task(id:content) {
                let input = content
                rendered = nil; confirmed = nil; problem = nil; copied = false
                guard !input.value.isEmpty else { return }
                do {
                    try await Task.sleep(for:.milliseconds(250))
                    let code = try await Task.detached { try CodeEngine.generate(input.value,as:input.kind) }.value
                    try Task.checkCancellation()
                    rendered = code; confirmed = input
                } catch { if !Task.isCancelled { problem = error.localizedDescription } }
            }
    }
    private func save() {
        guard let code = result, let window = NSApp.keyWindow else { return }
        let panel = NSSavePanel()
        panel.canCreateDirectories = true
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = kind.rawValue + ".png"
        panel.beginSheetModal(for:window) { response in
            guard response == .OK, let target = panel.url else { return }
            do {
                let safety = try ExportDestination(target,folder:false,replace:true,inputs:Set(desk.originals.values))
                let scratch = try FileManager.default.url(for:.itemReplacementDirectory,in:.userDomainMask,
                                                          appropriateFor:target,create:true)
                defer { try? FileManager.default.removeItem(at:scratch) }
                let file = scratch.appendingPathComponent("barcode.png")
                try code.png.write(to:file,options:.withoutOverwriting)
                _ = try safety.publish(file,folderName:"")
                problem = "已保存 \(target.lastPathComponent)"
            } catch { problem = error.localizedDescription }
        }
    }
}
