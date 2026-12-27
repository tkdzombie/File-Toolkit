import SwiftUI

struct ContentControls: View {
    @EnvironmentObject var desk:Desk
    let page:Sheet
    private var key:ContentSession.Key { .init(page) }

    var body:some View {
        VStack(alignment:.leading,spacing:13) {
            if let session = desk.content, session.key == key, let layer = session.layer {
                if layer.items.isEmpty {
                    Text("本页没有可单独编辑的图文。").foregroundStyle(Color.dim)
                    Button("识别为 Word") { desk.changeTool(.docx) }
                } else {
                    HStack(spacing:3) {
                        Text(session.selection.map { $0.text == nil ? "图片" : "文字" } ?? "选择图文").fontWeight(.semibold)
                        Spacer()
                        IconButton("chevron.left","上一个对象") { step(session,layer:layer,by:-1) }
                        IconButton("chevron.right","下一个对象") { step(session,layer:layer,by:1) }
                    }
                    if let item = session.selection {
                        selection(item,layer:layer)
                    } else {
                        Text("双击修改，拖动移位。").foregroundStyle(Color.dim)
                    }
                    Toggle("显示可编辑区域",isOn:$desk.showEditableBounds)
                        .help("显示当前页上可单独选取的文字和图片")
                }
                actions
            } else if let session = desk.content, session.key == key, let message = session.problem {
                Text(message).foregroundStyle(Color.dim)
                actions
            } else {
                HStack(spacing:8) { ProgressView().controlSize(.small); Text("读取图文…").foregroundStyle(Color.dim) }
            }
        }
        .fixedSize(horizontal:false,vertical:true)
        .task(id:key) { await desk.inspectContent(page) }
    }
    private var actions:some View {
        VStack(alignment:.leading,spacing:10) {
            Divider().padding(.vertical,3)
            Button { desk.changeTool(.annotate) } label: { Label("添加文字或图片",systemImage:"plus") }
            Button { desk.changeTool(.redact) } label: { Label("遮盖敏感信息",systemImage:"eye.slash") }
                .help("常规编辑无法保证移除所有隐藏内容。需要脱敏时用遮盖工具导出图片型 PDF。")
        }.buttonStyle(.link)
    }
    private func step(_ session:ContentSession,layer:EditableContent,by step:Int) {
        guard !layer.items.isEmpty else { return }
        let current = layer.items.firstIndex(where:{$0.id == session.selected}) ?? (step < 0 ? 0 : -1)
        let index = (current+step+layer.items.count) % layer.items.count
        desk.content?.selected = layer.items[index].id
    }
    @ViewBuilder private func selection(_ item:EditableContent.Item,layer:EditableContent) -> some View {
        if let text = item.text {
            Text(text).font(.body).lineLimit(3).textSelection(.enabled)
                .padding(9).frame(maxWidth:.infinity,alignment:.leading).background(Color.pale,in:RoundedRectangle(cornerRadius:8))
        }
        Button { desk.editObject(item,layer:layer) } label: {
            Label(item.text == nil ? "替换图片…" : "修改文字…",systemImage:item.text == nil ? "photo" : "pencil")
                .frame(maxWidth:.infinity)
        }.controlSize(.large).disabled(item.text != nil && !item.horizontal)
        if item.text != nil && abs(item.angle) < 0.001 && item.pointSize > 0 {
            Button { desk.typesetObject(item,layer:layer) } label: {
                Label("段落排版…",systemImage:"text.alignleft").frame(maxWidth:.infinity)
            }.controlSize(.large).help("选取同一段中的相邻原文，调整字体、字号与行距")
        }
        if item.image != nil {
            Button { desk.openIllustration(item,layer:layer) } label: {
                Label("编辑插图…",systemImage:"crop").frame(maxWidth:.infinity)
            }.controlSize(.large).help("裁剪、翻转、调整不透明度，或复制为 PNG")
        }
        HStack(spacing:3) {
            if item.movable {
                IconButton("minus.magnifyingglass","缩小 10%") { adjust(item,layer:layer,scale:0.9) }
                IconButton("plus.magnifyingglass","放大 10%") { adjust(item,layer:layer,scale:1.1) }
                IconButton("rotate.right","向右旋转 90°") { adjust(item,layer:layer,turns:1) }
            }
            Spacer()
            IconButton("trash","移除所选对象，可用 ⌘Z 撤销") {
                desk.changeContent(.remove,item:item,layer:layer)
            }
        }
    }
    private func adjust(_ item:EditableContent.Item,layer:EditableContent,scale:CGFloat=1,turns:Int=0) {
        desk.changeContent(.transform(dx:0,dy:0,scale:scale,turns:turns),item:item,layer:layer)
    }
}

struct EditTextSheet:View {
    @EnvironmentObject var desk:Desk
    let draft:TextDraft
    @LocalState private var text = ""
    @LocalState private var ink = EditableContent.Ink.original
    @FocusState private var focused:Bool
    private var valid:Bool {
        guard desk.busy == nil, let value = draft.merged(text) else { return false }
        return value != draft.item.text || (!draft.partial && ink != .original)
    }
    var body:some View {
        VStack(alignment:.leading,spacing:18) {
            Text(draft.partial ? "修改所选文字" : "修改文字").font(.title2.bold())
            TextField("单行文字",text:$text).controlSize(.large).font(.system(size:17))
                .textFieldStyle(.roundedBorder).focused($focused).onSubmit { if valid { submit() } }
                .disabled(desk.busy != nil)
            if draft.partial {
                if let full = draft.merged(text) {
                    Text(full).lineLimit(3).truncationMode(.middle)
                        .frame(maxWidth:.infinity,alignment:.leading).padding(10)
                        .background(Color.pale,in:RoundedRectangle(cornerRadius:8))
                } else {
                    Text("请输入单行文字，整段不超过 1024 字。").foregroundStyle(Color.dim)
                }
            } else {
                Picker("颜色",selection:$ink) {
                    ForEach(EditableContent.Ink.allCases,id:\.self) { shade in Text(shade.rawValue).tag(shade) }
                }.pickerStyle(.segmented).disabled(desk.busy != nil)
            }
            Text("新文字适配原框。缺少原字体时使用系统字体。")
                .font(.callout).foregroundStyle(Color.dim)
            if let issue = desk.editText?.issue {
                Text(issue).font(.callout).foregroundStyle(.red).fixedSize(horizontal:false,vertical:true)
            }
            DraftActions(valid:valid,paragraph:false,submit:submit)
        }.padding(22).frame(width:460)
            .interactiveDismissDisabled(desk.busy != nil)
            .onChange(of:text) { _,_ in if desk.editText?.issue != nil { desk.editText?.issue = nil } }
            .onAppear { text = draft.value; focused = true }
    }
    private func submit() {
        desk.submitDraft(draft,text:text,ink:ink)
    }
}

struct ObjectCanvas:View {
    @EnvironmentObject var desk:Desk
    let page:Sheet
    @LocalState private var hover:Int?
    @LocalState private var moving:EditableContent.Item?
    @LocalState private var ghost:CGRect?
    @LocalState private var lastClick:(Int,Date,CGPoint)?

    var body:some View {
        if let session = desk.content, session.key == ContentSession.Key(page), let layer = session.layer {
            GeometryReader { geo in
                let size = geo.size
                Canvas { ctx,size in
                    func outline(_ rect:CGRect,color:Color,width:CGFloat,fill:Double = 0) {
                        let area = CGRect(x:rect.minX*size.width,y:rect.minY*size.height,
                                          width:rect.width*size.width,height:rect.height*size.height).insetBy(dx:-2,dy:-2)
                        let path = Path(roundedRect:area,cornerRadius:2)
                        if fill > 0 { ctx.fill(path,with:.color(color.opacity(fill))) }
                        if width >= 1.5 { ctx.stroke(path,with:.color(.white.opacity(0.9)),lineWidth:width+2) }
                        ctx.stroke(path,with:.color(color),lineWidth:width)
                    }
                    if desk.showEditableBounds {
                        for item in layer.items { outline(item.box,color:.brand.opacity(0.52),width:0.75) }
                    }
                    if let hover, hover != session.selected, let item = layer.items.first(where:{$0.id == hover}) {
                        outline(item.box,color:.brand,width:1.5,fill:0.06)
                    }
                    if let item = session.selection { outline(item.box,color:.brand,width:2,fill:0.045) }
                    if let ghost {
                        if let item=moving,item.container != nil { outline(item.limit,color:Color.brand.opacity(0.65),width:1) }
                        outline(ghost,color:.brand,width:1.5,fill:0.17)
                    }
                }.contentShape(Rectangle())
                    .onContinuousHover { phase in
                        if case .active(let p) = phase { hover = pick(p,size:size,layer:layer)?.id }
                        else { hover = nil }
                    }
                    .gesture(DragGesture(minimumDistance:0)
                        .onChanged { update($0,size:size,layer:layer) }
                        .onEnded { finish($0,size:size,layer:layer) })
                    .accessibilityLabel("页面图文。可用侧栏的上一个和下一个按钮选择。")
            }
        }
    }
    private func pick(_ point:CGPoint,size:CGSize,layer:EditableContent) -> EditableContent.Item? {
        guard size.width > 0 && size.height > 0 else { return nil }
        return layer.pick(CGPoint(x:point.x/size.width,y:point.y/size.height))
    }
    private func update(_ event:DragGesture.Value,size:CGSize,layer:EditableContent) {
        if moving == nil {
            moving = pick(event.startLocation,size:size,layer:layer)
            if desk.content?.selected != moving?.id { desk.content?.selected = moving?.id }
        }
        guard let item = moving, item.movable, hypot(event.translation.width,event.translation.height) >= 3 else {
            ghost = nil
            return
        }
        ghost = item.moved(dx:event.translation.width/size.width,dy:event.translation.height/size.height)
    }
    private func finish(_ event:DragGesture.Value,size:CGSize,layer:EditableContent) {
        update(event,size:size,layer:layer)
        defer { moving = nil; ghost = nil }
        guard let item = moving else { lastClick = nil; return }
        if let ghost {
            lastClick = nil
            let dx = ghost.minX-item.box.minX, dy = ghost.minY-item.box.minY
            if abs(dx)+abs(dy) > 0.00001 {
                desk.changeContent(.transform(dx:dx,dy:dy,scale:1,turns:0),item:item,layer:layer)
            }
        } else if let (id,time,p) = lastClick, id == item.id,
                  event.time.timeIntervalSince(time) <= NSEvent.doubleClickInterval, hypot(p.x-event.location.x,p.y-event.location.y) < 5 {
            lastClick = nil
            desk.editObject(item,layer:layer)
        } else { lastClick = (item.id,event.time,event.location) }
    }
}
