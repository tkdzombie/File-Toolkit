import SwiftUI
import PDFKit

struct AssemblyEditor:View {
    @EnvironmentObject private var desk:Desk
    private var split:Bool { desk.splittingOffice }
    private var kind:String { desk.pages.first.map { desk.original($0).pathExtension.lowercased() } ?? "" }
    private var action:Binding<AssemblyOptions.Action> {
        Binding(get:{ split ? .split:.merge },set:{ desk.options.assembly.action=$0 })
    }
    private var options:AssemblyOptions { desk.options.assembly }
    private var count:Int { desk.assemblyInfo?.selected.count ?? 0 }
    private var ready:Bool { desk.assemblyIssue==nil && (try? desk.job()) != nil }

    var body:some View {
        HStack(spacing:0) {
            if split { AssemblyParts() }
            else { AssemblySources() }
            Divider()
            VStack(spacing:0) {
                ScrollView {
                    VStack(alignment:.leading,spacing:19) {
                        Picker("操作",selection:action) {
                            Text("合并").tag(AssemblyOptions.Action.merge)
                            Text("拆分").tag(AssemblyOptions.Action.split)
                        }.pickerStyle(.segmented).labelsHidden().controlSize(.large)
                        if split {
                            if kind=="docx" { wordRules }
                            else if kind=="xlsx" || kind=="pptx" { pageRules }
                            Button { desk.options.assembly.action = .merge } label: {
                                Label("管理原件",systemImage:"list.bullet")
                            }.buttonStyle(.link)
                        } else { mergeControls }
                    }.lineSpacing(3).frame(maxWidth:.infinity,alignment:.leading).padding(17)
                }
                Divider()
                footer
            }.frame(width:252)
        }
        .task(id:desk.assemblyRequest) { await desk.prepareAssembly() }
        .sheet(item:$desk.assemblyProof) { proof in
            AssemblyViewer(previews:desk.previews,proof:proof).id(proof.id)
        }
    }

    @ViewBuilder private var mergeControls:some View {
        if let issue=desk.assemblyIssue {
            Text(issue).foregroundStyle(Color.dim).fixedSize(horizontal:false,vertical:true)
            if !desk.options.range.isEmpty { Button("清除选页") { desk.options.range="" }.buttonStyle(.link) }
        } else if desk.sourceCount<2 {
            Text("再加一份 \(kind.uppercased()) 即可合并。").foregroundStyle(Color.dim)
        } else {
            VStack(alignment:.leading,spacing:10) {
                Text("合并结果").font(.headline)
                if let job=try? desk.job() {
                    Label(job.name(job.pages,number:0),systemImage:"doc")
                        .lineLimit(2).truncationMode(.middle).foregroundStyle(Color.ink)
                }
                Text(mergeNotice).font(.callout).foregroundStyle(Color.dim)
                    .fixedSize(horizontal:false,vertical:true)
            }
            Button { Task { await desk.proofAssembly() } } label: {
                Label("预览合并件",systemImage:"eye").frame(maxWidth:.infinity)
            }.controlSize(.large).disabled(!ready)
        }
    }
    private var mergeNotice:String {
        switch kind {
        case "docx": return "每份原稿从新页开始"
        case "xlsx": return "同名表自动编号，保留隐藏表"
        default: return "保留原版式，幻灯片尺寸需一致"
        }
    }
    private var wordRules:some View {
        VStack(alignment:.leading,spacing:10) {
            Text("拆分方式").font(.headline)
            Picker("拆分方式",selection:$desk.options.assembly.word) {
                ForEach(AssemblyOptions.WordRule.allCases,id:\.self) { rule in Text(rule.rawValue).tag(rule) }
            }.labelsHidden().controlSize(.large)
            if options.word == .headings {
                Picker("标题级别",selection:$desk.options.assembly.level) {
                    Text("一级标题").tag(1)
                    ForEach(2..<10,id:\.self) { n in Text("到 \(n) 级标题").tag(n) }
                }.labelsHidden().controlSize(.large)
            }
        }
    }
    private var pageRules:some View {
        let sheets=kind=="xlsx"
        let size=desk.assemblyInfo?.shortest ?? desk.previousAssembly?.shortest
        return VStack(alignment:.leading,spacing:11) {
            Text((sheets ? "可见工作表":"幻灯片")+(desk.sourceCount==1 ? (size.map { " · \($0)" } ?? ""):"")).font(.headline)
            Picker("拆分方式",selection:$desk.options.assembly.custom) {
                Text("按数量").tag(false)
                Text("指定范围").tag(true)
            }.labelsHidden().pickerStyle(.segmented)
            if options.custom {
                TextField(size.map(PageSelection.splitExample) ?? "输入范围",text:$desk.options.assembly.ranges)
                    .textFieldStyle(.roundedBorder).controlSize(.large)
                    .accessibilityLabel(sheets ? "工作表序号范围":"幻灯片范围")
                Text("逗号分份，+ 合并").font(.caption).foregroundStyle(Color.dim)
            } else {
                HStack(spacing:10) {
                    Text("每份")
                    IntegerField("1",value:$desk.options.assembly.step).textFieldStyle(.roundedBorder)
                        .frame(width:63).controlSize(.large).accessibilityLabel("每份数量")
                    Text(sheets ? "张表":"页")
                    Spacer()
                    Stepper("每份数量",value:$desk.options.assembly.step,in:1...9999).labelsHidden()
                }
            }
            if sheets,let info=desk.assemblyInfo,!info.checks.isEmpty {
                let blocked=info.unavailable(freeze:options.freeze).count
                Divider().padding(.vertical,3)
                if info.firstBlocked != nil {
                    Text("所选文件中有工作表无法单独导出。请调整范围或取消勾选。")
                        .font(.callout).foregroundStyle(Color.paper(0x9F500B,0xF5B36A))
                        .fixedSize(horizontal:false,vertical:true)
                }
                if info.checks.values.contains(where:{ $0.values>0 }) {
                    Toggle("跨表公式转为值",isOn:$desk.options.assembly.freeze)
                        .help("仅在公式引用的表未一起导出时，使用文件中上次保存的计算结果。")
                    if info.valueCount>0 {
                        Text(options.freeze ? "\(info.valueCount) 处将使用上次保存的值，可能已过期。" :
                                "\(info.valueCount) 处公式引用了分开的表。一起导出可保留公式。")
                            .font(.callout).foregroundStyle(Color.dim).fixedSize(horizontal:false,vertical:true)
                    }
                }
                if blocked>0,blocked<info.selected.count {
                    Button("跳过这 \(blocked) 份") { desk.omitBlockedParts() }.buttonStyle(.link)
                }
            }
        }
    }
    private var footer:some View {
        VStack(spacing:13) {
            HStack(spacing:4) {
                DestinationPicker()
                Spacer(minLength:3)
                Text(kind.uppercased()).font(.callout.weight(.medium)).foregroundStyle(Color.dim)
            }
            HStack(spacing:5) {
                Button { desk.quickSave() } label: {
                    Text(split ? "导出 \(count) 份":"合并并保存").frame(maxWidth:.infinity).lineLimit(1)
                }.buttonStyle(FilledButton()).help("保存新副本 ⌘S")
                IconButton("square.and.arrow.up","另存为 ⇧⌘S") { desk.chooseOutput() }
            }.disabled(!ready)
        }.padding(16)
    }
}

private struct AssemblyViewer:View {
    let previews:PreviewSession
    @Environment(\.dismiss) private var dismiss
    let proof:AssemblyProof
    @LocalState private var index=0
    @LocalState private var zoom=false
    var body:some View {
        VStack(spacing:0) {
            HStack(spacing:14) {
                Label(proof.title,systemImage:"doc").font(.headline).lineLimit(1).truncationMode(.middle)
                Spacer()
                Button("完成") { dismiss() }.keyboardShortcut(.cancelAction)
            }.padding(14)
            Divider()
            GeometryReader { geo in
                let page=proof.pages[index]
                let w=max(120,geo.size.width-28),h=max(120,geo.size.height-28)
                ScrollView([.horizontal,.vertical]) {
                    PreviewImage(session: previews, request:RenderRequest(pages:[page],pixels:zoom ? 2880:1560)) { image in
                        Image(nsImage:image).resizable().scaledToFit()
                            .shadow(color:.black.opacity(0.15),radius:3,y:2)
                    }.frame(width:zoom ? w*1.8:w,height:zoom ? h*1.8:h)
                        .padding(14).contentShape(Rectangle()).onTapGesture(count:2) { zoom.toggle() }
                }.id(page.id).background(Color.deskBG)
            }
            Divider()
            HStack(spacing:14) {
                Text("排版预览").font(.callout).foregroundStyle(Color.dim)
                Spacer()
                Button { index=max(0,index-1) } label: { Image(systemName:"chevron.left") }
                    .disabled(index==0).keyboardShortcut(.leftArrow,modifiers:[]).accessibilityLabel("上一页")
                Text("\(index+1) / \(proof.pages.count)").monospacedDigit().frame(minWidth:66)
                Button { index=min(proof.pages.count-1,index+1) } label: { Image(systemName:"chevron.right") }
                    .disabled(index+1>=proof.pages.count).keyboardShortcut(.rightArrow,modifiers:[]).accessibilityLabel("下一页")
                Spacer()
                Button(zoom ? "适合窗口":"放大查看") { zoom.toggle() }
            }.padding(14)
        }.frame(width:770,height:510).background(Color.paperBG).foregroundStyle(Color.ink)
    }
}
