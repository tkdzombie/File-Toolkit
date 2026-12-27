import SwiftUI

struct PageMenu: View {
    @EnvironmentObject var desk: Desk
    let included:Set<Int>
    var body: some View {
        Menu {
            if let id = desk.selected {
                Button("复制当前页") { desk.duplicate(id) }
                Button("插入空白页") { desk.insertBlank(after:id) }
            }
            Button("全部倒序") { desk.reverseOrder() }.disabled(desk.pages.count < 2)
            if [.organize, .photo].contains(desk.tool), desk.options.grouping == .together, desk.pages.count > 2 {
                Menu("双面扫描交错合并") {
                    Button("正面顺序，背面顺序") { desk.interleave(reverseBack:false) }
                    Button("正面顺序，背面逆序") { desk.interleave(reverseBack:true) }
                }
            }
            Button(included.isEmpty ? "全部右转 90°" : "所选页右转 90°") { desk.rotateRange() }
            Divider()
            ForEach(PageFilter.allCases, id: \.self) { mode in
                Button("选中" + mode.rawValue) { desk.filterPages(mode) }
            }
            if included.count != desk.pages.count {
                Button("全选页面") { desk.selectAllPages() }
            }
            if !included.isEmpty {
                Button("反选") { desk.invertRange() }.disabled(included.count >= desk.pages.count)
                Button("取消选择") { desk.clearRange() }
                Button("移除选中页", role: .destructive) { desk.removeRange() }.disabled(included.count >= desk.pages.count)
            }
        } label: {
            Label("管理", systemImage: "ellipsis.circle")
        }.menuStyle(.borderlessButton).fixedSize().help("页面管理 · 按住 ⌘ 点选或 ⇧ 连选")
    }
}

struct PageBoard:View {
    @EnvironmentObject var desk:Desk
    @LocalState private var dropID:UUID?
    @LocalState private var number = ""
    @FocusState private var jumpFocused:Bool
    @LocalState private var compact = false

    var body:some View {
        let included = desk.explicitRange
        let showSource = !compact && desk.sourceCount > 1
        let minWidth:CGFloat = compact ? 96 : 131
        ScrollViewReader { proxy in
            VStack(spacing:0) {
                HStack(spacing:6) {
                    IconButton("rectangle.split.3x1", "返回单页 ⌘1") { desk.overview = false }
                    Text(included.isEmpty ? "\(desk.pages.count) 页" : "已选 \(included.count) 页")
                        .fontWeight(.semibold).monospacedDigit().lineLimit(1)
                    if !included.isEmpty {
                        IconButton("xmark.circle.fill","取消选择，导出全部") { desk.clearRange() }
                    }
                    PageMenu(included:included)
                    Spacer(minLength:4)
                    IconButton("doc.on.doc","复制页面 ⌘D") { desk.duplicateSelection() }
                    IconButton("rotate.left","向左旋转") { desk.rotateSelection(steps:3) }
                    IconButton("rotate.right","向右旋转 ⌘R") { desk.rotateSelection() }
                    IconButton("trash","移除页面") {
                        if included.isEmpty, let id = desk.selected { desk.delete(id) }
                        else { desk.removeRange() }
                    }.disabled(desk.pages.count <= max(1,included.count))
                    Divider().frame(height:17).padding(.horizontal,3)
                    IconButton(compact ? "plus.magnifyingglass" : "minus.magnifyingglass", compact ? "放大缩略图" : "缩小缩略图") {
                        compact.toggle()
                    }
                    TextField("页码", text:$number)
                        .multilineTextAlignment(.center).frame(width:53)
                        .focused($jumpFocused)
                        .onChange(of:desk.focusJump) { _,_ in number = ""; jumpFocused = true }
                        .onSubmit {
                            guard desk.jumpTo(number) else {
                                desk.toast("请输入 1 到 \(desk.pages.count) 之间的页码")
                                return
                            }
                            if let id = desk.selected { proxy.scrollTo(id,anchor:.center) }
                            number = ""
                            desk.window?.makeFirstResponder(nil)
                        }.help("跳转到页码 ⌘J")
                }.padding(.horizontal,14).frame(height:50)
                Divider()
                ScrollView {
                    LazyVGrid(columns:[GridItem(.adaptive(minimum:minWidth),spacing:12)],spacing:13) {
                        ForEach(Array(desk.pages.enumerated()),id:\.element.id) { i,item in
                            tile(i,item,checked:included.contains(i),showSource:showSource).id(item.id)
                        }
                    }.padding(16)
                }.onAppear {
                    if let id = desk.selected, desk.index > 0 { proxy.scrollTo(id,anchor:.center) }
                }.onChange(of:desk.selected) { _,id in
                    if let id { proxy.scrollTo(id) }
                }.onChange(of:compact) { _,_ in
                    if let id = desk.selected { proxy.scrollTo(id,anchor:.center) }
                }
            }.background(Color.pale)
        }
    }
    private func tile(_ i:Int, _ item:Sheet, checked:Bool, showSource:Bool) -> some View {
        let active = item.id == desk.selected
        let file = desk.original(item)
        let label = item.sourceLabel(file)
        let tint = active || checked ? Color.linkInk : .dim
        return VStack(spacing:7) {
            PreviewImage(request:RenderRequest(pages:[item],pixels:256)) { image in
                Image(nsImage:image).resizable().scaledToFit()
                    .shadow(color:.black.opacity(0.16),radius:2,y:1)
            }.frame(maxWidth:.infinity).frame(height:compact ? 95 : 140)
            HStack(spacing:4) {
                Text("\(i+1)").font(.system(size:12,weight:.semibold)).monospacedDigit()
                    .foregroundStyle(active || checked ? Color.linkInk : Color.ink)
                if item.hasCrop { Image(systemName:"crop") }
                if !item.notes.isEmpty { Image(systemName:item.covered ? "rectangle.fill" : "pencil") }
                if showSource {
                    Text(label).lineLimit(1).truncationMode(.middle).font(.system(size:11))
                }
            }.font(.caption).foregroundStyle(tint)
        }
        .padding(.horizontal,10).padding(.vertical,9).frame(maxWidth:.infinity)
        .background(checked ? Color.linkInk.opacity(0.11) : Color.paperBG.opacity(0.65),in:RoundedRectangle(cornerRadius:10))
        .overlay {
            RoundedRectangle(cornerRadius:10)
                .strokeBorder(Color.linkInk.opacity(dropID == item.id ? 1 : active ? 0.84 : checked ? 0.42 : 0),lineWidth:dropID == item.id ? 3 : 1.6)
        }
        .overlay(alignment:.topTrailing) {
            if let name = item.chapter {
                Image(systemName:"bookmark.fill").font(.system(size:13)).foregroundStyle(.orange)
                    .shadow(color:.black.opacity(0.16),radius:1).padding(8).help(name)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(count:2) { desk.select(i); desk.overview = false }
        .onTapGesture { desk.clickPage(i,modifiers:NSEvent.modifierFlags) }
        .help("\(item.sourceDescription(file))\n双击预览，拖动排序")
        .accessibilityLabel("第 \(i+1) 页，\(label)")
        .draggable(item.id.uuidString)
        .dropDestination(for:String.self) { items, _ in
            guard let dragged = items.first.flatMap(UUID.init(uuidString:)),
                  desk.pages.contains(where:{ $0.id == dragged }) else { return false }
            desk.moveBatch(dragged,to:i)
            return true
        } isTargeted: { over in dropID = over ? item.id : nil }
        .overlay(alignment:.topLeading) {
            Button { desk.togglePage(i) } label:{
                Image(systemName:checked ? "checkmark.circle.fill" : "circle")
                    .font(.system(size:17,weight:.medium)).foregroundStyle(checked ? Color.linkInk : Color.dim.opacity(0.55))
                    .background(Color.paperBG,in:Circle()).frame(width:32,height:32).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel(checked ? "取消第 \(i+1) 页" : "选择第 \(i+1) 页")
        }
        .contextMenu {
            Button("单页预览") { desk.select(i); desk.overview = false }
            Button("编辑书签") { desk.select(i); desk.changeTool(.outline) }
            Button("在后面插入空白页") { desk.insertBlank(after:item.id) }
            Divider()
            Button("移到最前") { desk.moveBatch(item.id,to:0) }
            Button("移到最后") { desk.moveBatch(item.id,to:desk.pages.count-1) }
            Button("仅导出此页") { desk.select(i); desk.clearRange(); desk.togglePage(i) }
            Button("移除此页") { desk.delete(item.id) }
        }
    }
}
