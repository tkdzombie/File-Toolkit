import SwiftUI
import UniformTypeIdentifiers

struct Root: View {
    @EnvironmentObject var desk: Desk
    @LocalState private var targeted = false
    @LocalState private var queueTargets: [Tool: CGRect] = [:]
    @LocalState private var queuing = false
    @LocalState private var queuedTool: Tool?
    var body: some View {
        ZStack {
            Group {
                if !desk.home, let tool = desk.tool, let page = desk.current {
                    Editor(tool: tool, page: page).modifier(FileDropTarget(tool: nil, active: $targeted))
                }
                else { Home() }
            }.disabled(desk.busy != nil)
                .onPreferenceChange(TargetFrames.self) { queueTargets = $0 }
            if let hint = desk.hint, desk.busy == nil {
                VStack {
                    Spacer()
                    Text(hint).fontWeight(.medium).foregroundStyle(.white).padding(12)
                        .background(Color.black.opacity(0.8), in: Capsule())
                }.padding(.bottom, 62).allowsHitTesting(false)
            }
            if let message = desk.busy {
                Color.black.opacity(0.14)
                    .onDrop(of: [UTType.fileURL], delegate: HomeDrop(desk: desk, frames: queueTargets,
                            active: $queuing, highlighted: $queuedTool))
                VStack(spacing: 16) {
                    ProgressView().controlSize(.regular)
                    Text(message).fontWeight(.medium).lineLimit(2).truncationMode(.middle).lineSpacing(5)
                        .multilineTextAlignment(.center).frame(width: 310)
                    if queuing { Text("加入队列 · " + (queuedTool?.title ?? "自动识别")).foregroundStyle(Color.linkInk) }
                    else if !desk.pending.isEmpty { Text("等待中 \(desk.pending.count) 项").foregroundStyle(Color.dim) }
                    if desk.canCancel {
                        HStack {
                            Button("取消") { desk.cancel() }.keyboardShortcut(.cancelAction)
                            if !desk.pending.isEmpty { Button("全部取消") { desk.cancelAll() } }
                        }
                    }
                }.padding(28).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
                    .shadow(color: .black.opacity(0.12), radius: 20, y: 6)
            } else if targeted {
                RoundedRectangle(cornerRadius: 18).fill(Color.paperBG.opacity(0.96))
                    .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(Color.linkInk, style: StrokeStyle(lineWidth: 2, dash: [7,6])))
                    .overlay(Label("松开以添加文件", systemImage: "plus.circle.fill").font(.title2.bold()).foregroundStyle(Color.linkInk))
                    .padding(12).allowsHitTesting(false)
            }
        }.frame(minWidth: 885, minHeight: 575)
            .background(Color.paperBG.ignoresSafeArea()).foregroundStyle(Color.ink).tint(Color.linkInk)
            .sheet(item: $desk.failedImport, onDismiss: desk.resumeQueue) { issue in
                ImportRecoveryPanel(request: issue).environmentObject(desk)
            }
            .alert("未能完成操作", isPresented: Binding(get: { desk.error != nil && desk.failedImport == nil }, set: { if !$0 && desk.failedImport == nil { desk.error = nil; desk.resumeQueue() } })) {
                Button("好", role: .cancel) {}
            } message: { Text(desk.error ?? "") }
            .alert("结束当前编辑？", isPresented: $desk.confirmReset) {
                Button("继续编辑", role: .cancel) {}
                Button(desk.pending.isEmpty ? "返回首页" : "放弃修改并处理下一项", role: .destructive) {
                    desk.reset()
                    desk.resumeQueue()
                }
            } message: { Text("未导出的页面调整会丢失，原文件不受影响。") }
            .sheet(isPresented: $desk.help) { Guide() }
            .sheet(item: $desk.proof, onDismiss:desk.openPendingProof) { proof in
                ProofEditor(proof:proof).id(proof.id).environmentObject(desk)
            }
            .sheet(item: $desk.review) { ComparisonViewer(report:$0).environmentObject(desk) }
            .sheet(item: $desk.form) { FormEditor(draft:$0).environmentObject(desk) }
            .sheet(item:$desk.deliveryDraft,onDismiss:desk.resumeAfterDelivery) {
                DeliveryEditor(draft:$0).environmentObject(desk)
            }
            .sheet(item:$desk.editPicture) { IllustrationEditor(draft:$0).environmentObject(desk) }
            .sheet(item:$desk.commentDraft,onDismiss:desk.resumeQueue) {
                CommentEditor(draft:$0).environmentObject(desk)
            }
            .sheet(item:$desk.importedDraft,onDismiss:desk.resumeQueue) {
                ImportedCommentEditor(draft:$0).environmentObject(desk)
            }
            .sheet(item:$desk.editText) { draft in
                if let region = draft.paragraph {
                    ParagraphEditor(draft:draft,region:region).environmentObject(desk)
                } else { EditTextSheet(draft:draft).environmentObject(desk) }
            }
            .sheet(isPresented:$desk.codeMaker) { CodeMaker().environmentObject(desk) }
            .sheet(isPresented: $desk.searchPresented, onDismiss: {
                if let choice = desk.chosenTool {
                    desk.chosenTool = nil
                    desk.chooseFiles(for: choice.tool, sizing: choice.sizing, rasterFormat: choice.format)
                }
            }) { ToolSearch().environmentObject(desk) }
    }
}

struct Guide: View {
    @EnvironmentObject var desk: Desk
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 42, height: 42)
                Text("使用 File Toolkit").font(.title2.bold())
                Spacer()
                Button("完成") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            Divider()
            row("拖入", "Office 或图片转 PDF，多份 PDF 合并，单份 PDF 打开编辑。")
            row("Word 排版", "DOC 和 DOCX 可用本机 Microsoft Word 导出并核对页数。用 LibreOffice 时请先检查分页。")
            row("快捷盘", "访达按住半秒再拖，松开预览。首页可改为按 ⌥ 触发或只留菜单栏。")
            row("菜单栏", "拖到图标预览，点标题换工具。点击图标还可粘贴截图取字。")
            row("选工具", "⌘K 搜索。拖到图标直接用，点击图标先预览。")
            row("文档拆合", "拖入同格式原件合并。单份按章节、工作表或幻灯片拆分。")
            row("整理", "⌘2 总览，勾选多页一起拖动。⌘1 回到单页，⌘Z 撤销。")
            row("选区", "PDF 可直接拖选文字。⇧⌘A 框选取字、提表或拷图。")
            row("保存", "⌘S 快速导出，同名自动编号。⇧⌘S 另存为。")
            row("接着做", "把结果拖到下一项工具，或按 ⌘C 复制文件。")
            row("下次复用", "点闪电记住设置，右键工具可清除。")
            Divider()
            HStack {
                Text("DOC / DOCX 转 PDF · \(desk.wordEngine.rawValue)")
                if !WordConverter.hasOffice {
                    Link("下载 LibreOffice",destination:URL(string:"https://www.libreoffice.org/download/")!)
                }
            }.font(.callout).foregroundStyle(Color.dim)
            Text("普通裁剪可恢复框外内容。隐藏敏感信息请用“遮盖信息”。")
                .font(.callout).foregroundStyle(Color.dim)
        }.padding(26).frame(width: 540)
    }
    func row(_ heading: String, _ body: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(heading).fontWeight(.semibold).frame(width: 78, alignment: .leading)
            Text(body).lineSpacing(4).fixedSize(horizontal: false, vertical: true)
        }
    }
}
