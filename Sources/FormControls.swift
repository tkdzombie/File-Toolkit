import SwiftUI

struct FormControls: View {
    @EnvironmentObject var desk: Desk
    var body: some View {
        VStack(alignment:.leading,spacing:14) {
            if FormDraft.complete(desk.pages) {
                Button { desk.openForm() } label: {
                    Label(desk.formFilled ? "继续填写" : "填写字段",systemImage:"list.bullet.rectangle")
                        .frame(maxWidth:.infinity)
                }.controlSize(.large)
                Toggle("固定字段与批注",isOn:$desk.options.flatten)
                Text(desk.options.flatten ? "保留可见内容，不能继续填表。" : "保留可编辑的表单字段。")
                    .font(.callout).foregroundStyle(Color.dim).fixedSize(horizontal:false,vertical:true)
                if !desk.options.range.isEmpty {
                    Button("恢复全部页码") { desk.options.range = ""; desk.rangeAnchor = nil }.buttonStyle(.link)
                }
            } else {
                Text("请使用一份未经裁剪、签注或重排的 PDF 表单。").foregroundStyle(Color.dim)
                    .fixedSize(horizontal:false,vertical:true)
            }
            Divider()
            Button("普通文档用「填写签名」") { desk.changeTool(.annotate) }.buttonStyle(.link).font(.callout)
        }
    }
}

struct FormEditor: View {
    @EnvironmentObject var desk: Desk
    @Environment(\.dismiss) var dismiss
    @LocalState private var draft: FormDraft
    @LocalState private var index: Int
    @LocalState private var image: NSImage?
    @LocalState private var failure: String?
    @LocalState private var zoom: CGFloat = 1
    @FocusState private var focus: String?
    private struct Request: Equatable { let index:Int; let values:[String:String] }
    init(draft:FormDraft) {
        _draft = .init(initialValue:draft)
        _index = .init(initialValue:draft.fields.first?.page ?? 0)
    }
    private func binding(_ field:FormDraft.Field) -> Binding<String> {
        Binding(get:{ draft.values[field.name] ?? "" },set:{
            draft.values[field.name] = $0
            index = field.page
            desk.formProblem = nil
        })
    }
    @ViewBuilder private func control(_ field:FormDraft.Field) -> some View {
        let value = binding(field)
        if field.kind == .check {
            let on = field.choices.first ?? "Yes"
            Toggle(field.label,isOn:Binding(get:{value.wrappedValue == on},set:{value.wrappedValue = $0 ? on : "Off"}))
        } else {
            VStack(alignment:.leading,spacing:7) {
                Text(field.label).fontWeight(.medium).fixedSize(horizontal:false,vertical:true)
                if field.kind == .text {
                    if field.multiline {
                        TextField("输入多行文字",text:value,axis:.vertical).lineLimit(3...8)
                            .focused($focus,equals:field.id)
                    } else {
                        TextField("输入文字",text:value).focused($focus,equals:field.id)
                    }
                } else {
                    Picker(field.label,selection:value) {
                        if !field.choices.contains(value.wrappedValue) {
                            Text(value.wrappedValue.isEmpty || value.wrappedValue == "Off" ? "请选择" : value.wrappedValue)
                                .tag(value.wrappedValue)
                        }
                        ForEach(field.choices.indices,id:\.self) { i in Text(field.titles[i]).tag(field.choices[i]) }
                    }.labelsHidden().frame(maxWidth:.infinity)
                }
            }.textFieldStyle(.roundedBorder).controlSize(.large)
        }
    }
    var body: some View {
        VStack(spacing:0) {
            HStack {
                Text("填写表单").font(.headline)
                Text("\(draft.fields.count) 个字段").foregroundStyle(Color.dim)
                Spacer()
                IconButton("chevron.left","上一页") { index -= 1 }.disabled(index == 0)
                Text("\(index+1) / \(draft.pages.count)").monospacedDigit()
                IconButton("chevron.right","下一页") { index += 1 }.disabled(index == draft.pages.count-1)
                IconButton("minus.magnifyingglass","缩小") { zoom = max(1,zoom-0.5) }.disabled(zoom <= 1)
                IconButton("plus.magnifyingglass","放大") { zoom = min(4,zoom+0.5) }.disabled(zoom >= 4)
            }.padding(.horizontal,16).frame(height:54)
            Divider()
            HStack(spacing:0) {
                ZStack {
                    Color.deskBG
                    if let failure { Text(failure).foregroundStyle(Color.dim).padding() }
                    else if let image {
                        GeometryReader { geo in
                            ScrollView([.horizontal,.vertical]) {
                                Image(nsImage:image).resizable().scaledToFit()
                                    .shadow(color:.black.opacity(0.1),radius:7,y:3)
                                    .padding(16).frame(width:geo.size.width*zoom,height:geo.size.height*zoom)
                            }
                        }
                    } else { ProgressView() }
                }
                Divider()
                ScrollView {
                    LazyVStack(alignment:.leading,spacing:17) {
                        ForEach(draft.fields) { field in
                            if draft.pages.count > 1 {
                                Button("第 \(field.page+1) 页") { index = field.page }.font(.caption).buttonStyle(.link)
                            }
                            control(field)
                        }
                    }.padding(18)
                }.frame(width:286)
            }
            Divider()
            HStack(spacing:12) {
                if let reason = draft.issue ?? desk.formProblem { Text(reason).font(.callout).foregroundStyle(.red).lineLimit(2) }
                else { Text("应用后可撤销 · 原件保持不变").foregroundStyle(Color.dim).font(.callout) }
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("应用") { desk.applyForm(draft) }.buttonStyle(.borderedProminent).keyboardShortcut("s",modifiers:.command)
                    .disabled(draft.issue != nil || draft.original == draft.values)
            }.padding(14)
        }.frame(width:775,height:508).background(Color.paperBG)
            .disabled(desk.busy != nil)
            .interactiveDismissDisabled(desk.busy != nil || draft.values != draft.original)
            .overlay {
                if let progress = desk.busy {
                    VStack(spacing:12) {
                        ProgressView()
                        Text(progress)
                        if desk.canCancel { Button("停止") { desk.cancel() } }
                    }.padding(26).background(.regularMaterial,in:RoundedRectangle(cornerRadius:14))
                }
            }
            .onChange(of:focus) { _,id in if let field = draft.fields.first(where:{$0.id == id}) { index = field.page } }
            .onChange(of:index) { _,_ in image = nil }
            .task(id:Request(index:index,values:draft.values)) {
                let copy = draft, position = index
                do {
                    try await Task.sleep(for:.milliseconds(170))
                    let result = try await Task.detached { try copy.preview(position) }.value
                    try Task.checkCancellation()
                    image = result
                    failure = nil
                } catch { if !Task.isCancelled { failure = error.localizedDescription } }
            }
    }
}
