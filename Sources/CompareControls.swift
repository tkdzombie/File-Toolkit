import SwiftUI

struct CompareControls: View {
    @EnvironmentObject var desk: Desk
    var body: some View {
        let pair = (try? desk.job())?.comparisonSides
        VStack(alignment:.leading,spacing:14) {
            Picker("比对模式",selection:Binding(get:{desk.tool ?? .compare},set:{desk.changeTool($0)})) {
                Text("文字").tag(Tool.compare)
                Text("页面").tag(Tool.visual)
            }.pickerStyle(.segmented).labelsHidden()
            if let pair {
                VStack(spacing:9) {
                    side("原版",name:pair.leftName)
                    side("新版",name:pair.rightName)
                }
                Button { desk.options.compare.reverse.toggle() } label: {
                    Label("交换顺序",systemImage:"arrow.up.arrow.down").frame(maxWidth:.infinity)
                }
                if desk.tool == .visual {
                    Text("灵敏度").fontWeight(.semibold)
                    Picker("灵敏度",selection:$desk.options.compare.tolerance) {
                        Text("低").tag(72)
                        Text("中").tag(24)
                        Text("高").tag(4)
                    }.pickerStyle(.segmented).labelsHidden()
                    Text("按页序比对画面，位置偏移也会标出。").font(.caption).foregroundStyle(Color.dim)
                        .fixedSize(horizontal:false, vertical:true)
                } else {
                    Toggle("忽略空格",isOn:$desk.options.compare.ignoreSpace)
                    Toggle("只看差异",isOn:$desk.options.compare.changesOnly)
                    Toggle("重新识别整页",isOn:$desk.options.forceOCR)
                    Button { desk.previewComparison() } label: {
                        Label("查看差异",systemImage:"text.magnifyingglass").frame(maxWidth:.infinity)
                    }.controlSize(.large)
                    Text("逐行比较文字。扫描件请核对识别结果。").font(.caption).foregroundStyle(Color.dim)
                        .fixedSize(horizontal:false, vertical:true)
                }
            } else {
                Text("添加两份文件，或选中两页。").font(.callout).foregroundStyle(Color.dim)
                Button { desk.chooseFiles() } label: { Label("添加文件…",systemImage:"plus").frame(maxWidth:.infinity) }
                    .controlSize(.large)
            }
        }
    }
    @ViewBuilder func side(_ title:String,name:String) -> some View {
        HStack(spacing:8) {
            Text(title).foregroundStyle(Color.dim)
            Text(name).lineLimit(2).truncationMode(.middle).frame(maxWidth:.infinity,alignment:.leading).help(name)
        }.font(.callout)
    }
}

struct ComparisonViewer: View {
    @EnvironmentObject var desk: Desk
    @Environment(\.dismiss) private var dismiss
    let report: TextComparison
    @LocalState private var filter: TextComparison.Kind?
    @LocalState private var query = ""
    private var rows: [TextComparison.Row] {
        report.rows.filter { row in
            if desk.options.compare.changesOnly && !row.changed { return false }
            if let filter, row.kind != filter { return false }
            if query.isEmpty { return true }
            return row.left?.text.localizedCaseInsensitiveContains(query) == true ||
                row.right?.text.localizedCaseInsensitiveContains(query) == true
        }
    }
    var body: some View {
        let visible = rows
        VStack(spacing:0) {
            HStack(spacing:14) {
                Text(report.changes == 0 ? "未发现文字差异" : "\(report.changes) 行差异").font(.headline)
                Spacer()
                TextField("筛选文字",text:$query).textFieldStyle(.roundedBorder).frame(width:145)
                Picker("筛选",selection:$filter) {
                    Text("所有类型").tag(TextComparison.Kind?.none)
                    ForEach([TextComparison.Kind.edited,.added,.removed],id:\.self) { kind in Text(kind.rawValue).tag(Optional(kind)) }
                }.labelsHidden().frame(width:108)
                Toggle("只看差异",isOn:$desk.options.compare.changesOnly)
            }.padding(16)
            Divider()
            HStack(spacing:24) {
                heading("原版",name:report.left)
                heading("新版",name:report.right)
            }.padding(.horizontal,18).frame(height:44).background(Color.pale)
            Divider()
            if visible.isEmpty {
                Text("没有符合条件的行").foregroundStyle(Color.dim).frame(maxWidth:.infinity,maxHeight:.infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing:0) {
                        ForEach(visible) { row in
                            HStack(alignment:.top,spacing:0) {
                                cell(row.left,row:row,isLeft:true)
                                Divider()
                                cell(row.right,row:row,isLeft:false)
                            }
                            Divider()
                        }
                    }.textSelection(.enabled)
                }
            }
            Divider()
            HStack {
                Text(query.isEmpty && filter == nil ? "离线 HTML · \(desk.options.compare.changesOnly ? "仅差异" : "完整内容")" : "文字和类型筛选仅用于预览")
                    .foregroundStyle(Color.dim).font(.callout)
                Spacer()
                Button("关闭") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("导出报告") {
                    dismiss()
                    do {
                        var job = try desk.job()
                        job.review = report
                        desk.save(job,to:try job.automaticDestination(in:desk.directory),replace:false)
                    } catch { desk.error = error.localizedDescription }
                }.buttonStyle(.borderedProminent).keyboardShortcut("s",modifiers:.command)
            }.padding(14)
        }.frame(width:808,height:512).background(Color.paperBG)
    }
    func heading(_ label:String,name:String) -> some View {
        HStack {
            Text(label).fontWeight(.semibold)
            Text(name).foregroundStyle(Color.dim).lineLimit(1).truncationMode(.middle)
        }.frame(maxWidth:.infinity,alignment:.leading).help(name)
    }
    func cell(_ cell:TextComparison.Cell?,row:TextComparison.Row,isLeft:Bool) -> some View {
        let color = isLeft ? Color.paper(0xAB3033,0xFF8E93) : Color.paper(0x097452,0x6CDBAE)
        return VStack(alignment:.leading,spacing:4) {
            if let cell {
                Text("第 \(cell.page) 页 · \(row.kind.rawValue)").font(.caption).foregroundStyle(row.changed ? color : Color.dim)
                Text(attributed(cell,left:isLeft,color:color)).font(.system(size:14)).lineSpacing(3)
                    .fixedSize(horizontal:false,vertical:true)
            }
        }.padding(.vertical,11).padding(.horizontal,18)
            .frame(maxWidth:.infinity,alignment:.topLeading)
            .background(row.changed ? color.opacity(0.05) : Color.clear)
    }
    func attributed(_ value:TextComparison.Cell,left:Bool,color:Color) -> AttributedString {
        var result = AttributedString()
        for part in value.pieces {
            var text = AttributedString(part.text)
            if part.marked {
                text.foregroundColor = color
                text.backgroundColor = color.opacity(0.14)
                if left { text.strikethroughStyle = .single }
                else { text.underlineStyle = .single }
            }
            result.append(text)
        }
        return result
    }
}
