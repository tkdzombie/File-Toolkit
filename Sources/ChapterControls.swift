import SwiftUI

struct SplitControls: View {
    @EnvironmentObject var desk: Desk
    private var problem: String? {
        do { _ = try desk.job(); return nil }
        catch { return error.localizedDescription }
    }
    var body: some View {
        VStack(alignment:.leading,spacing:10) {
            Text("拆分方式").fontWeight(.semibold)
            Picker("拆分方式",selection:$desk.options.splitMode) {
                ForEach(SplitMode.allCases,id:\.self) { Text($0.rawValue).tag($0) }
            }.labelsHidden()
            switch desk.options.splitMode {
            case .bytes:
                HStack(spacing:6) {
                    Text("每份 ≤")
                    IntegerField("体积上限",value:$desk.options.splitLimitKB)
                        .multilineTextAlignment(.center)
                    Text("KB")
                }
                HStack(spacing:6) {
                    ForEach([1,5,10,20],id:\.self) { mb in
                        Button("\(mb) MB") { desk.options.splitLimitKB = mb * 1_000 }
                    }
                }.buttonStyle(.link).controlSize(.small)
                Text("逐页分份，保留原画质。").font(.caption).foregroundStyle(Color.dim)
            case .size:
                count("每份",$desk.options.splitSize,"页")
            case .equal:
                count("分成",$desk.options.partsCount,"份")
            case .ranges:
                let counts=Dictionary(grouping:desk.pages,by:\.fileGroup).values.map(\.count)
                let hint=PageSelection.splitExample(counts.min() ?? 1)
                TextField(hint,text:$desk.options.parts)
                Text("逗号分份，+ 合并").font(.caption).foregroundStyle(Color.dim)
                if !desk.options.range.isEmpty {
                    Button("按原页码拆分") { desk.options.range = "" }
                        .help("当前范围内的页面从 1 开始重新计数。点此取消范围。")
                }
            case .bookmarks:
                let depth=BookmarkTree(desk.pages).depth
                if depth>1 {
                    Picker("拆到",selection:$desk.options.bookmarkDepth) {
                        ForEach(1...depth,id:\.self) { i in Text("第 \(i) 级").tag(i) }
                    }
                }
                Button("编辑书签…") { desk.changeTool(.outline) }
            case .parity:
                Text("先奇数页，后偶数页").font(.caption).foregroundStyle(Color.dim)
            }
            if desk.sourceCount > 1 { Text("每个文件分别拆分").font(.caption).foregroundStyle(Color.dim) }
            if let problem {
                Text(problem).font(.caption).foregroundStyle(.orange).fixedSize(horizontal:false,vertical:true)
            }
        }.textFieldStyle(.roundedBorder).controlSize(.large)
    }
    private func count(_ prefix:String,_ value:Binding<Int>,_ unit:String) -> some View {
        HStack(spacing:7) {
            Text(prefix)
            IntegerField(prefix,value:value)
                .multilineTextAlignment(.center).frame(width:74)
            Stepper("",value:value,in:1...max(1,desk.pages.count)).labelsHidden()
            Text(unit)
        }
    }
}

struct OutlineControls:View {
    @EnvironmentObject var desk:Desk
    let page:Sheet
    @LocalState private var selected:UUID?
    @LocalState private var draft=""
    @LocalState private var adding=false
    @LocalState private var editing=false
    @LocalState private var query=""
    @FocusState private var focused:Bool

    private func choose(_ node:BookmarkTree.Row) {
        focused=false
        adding=false
        editing=false
        selected=node.id
        draft=node.mark.title
        desk.select(node.page)
    }

    var body:some View {
        let clipped=desk.options.clipToPixels
        let tree=BookmarkTree(desk.pages,visibleOnly:clipped)
        let picked=selected.flatMap { tree.positions[$0] }
        let position=picked.flatMap { tree.rows[$0].page==desk.index ? $0:nil } ?? tree.rows.firstIndex { $0.page==desk.index }
        let node=position.map { tree.rows[$0] }
        VStack(alignment:.leading,spacing:10) {
            HStack {
                Text("第 \(desk.index+1) 页").fontWeight(.semibold)
                Spacer()
                IconButton("plus","本页添加书签") { editing=false;adding=true;draft="";focused=true }
                Menu {
                    Button("用文件名填入") { focused=false;desk.useFileTitles() }.disabled(clipped)
                    Button("同级按页码排序") { focused=false;desk.sortBookmarks() }.disabled(tree.rows.isEmpty)
                    if let node,let pos=position {
                        Divider()
                        if node.end>pos+1 {
                            Button(node.mark.expanded ? "导出时折叠":"导出时展开") { desk.adjustBookmark(node.id,.toggleOpen) }
                        }
                        Button("目标改为上一页") { desk.adjustBookmark(node.id,.retarget(node.page-1)) }.disabled(node.page==0)
                        Button("目标改为下一页") { desk.adjustBookmark(node.id,.retarget(node.page+1)) }.disabled(node.page+1>=desk.pages.count)
                    }
                } label:{ Image(systemName:"ellipsis.circle") }.menuStyle(.borderlessButton)
                    .menuIndicator(.hidden).fixedSize().accessibilityLabel("书签操作")
            }
            TextField(adding ? "新书签标题":"输入书签标题",text:Binding(get:{ draft },set:{ value in
                draft=value
                guard !Chapters.title(value).isEmpty else { return }
                if !adding,let id=node?.id {
                    desk.renameBookmark(id,value,continuing:editing)
                } else if let id=desk.addBookmark(value,on:desk.index,after:node?.id) {
                    selected=id
                    adding=false
                }
                editing=true
            })).focused($focused).onSubmit { focused=false }
                .textFieldStyle(.roundedBorder).controlSize(.large)
            if let node,let i=position,!adding {
                HStack(spacing:3) {
                    IconButton("arrow.up","上移书签") { desk.adjustBookmark(node.id,.up) }.disabled(tree.previous(i)==nil)
                    IconButton("arrow.down","下移书签") { desk.adjustBookmark(node.id,.down) }.disabled(tree.next(i)==nil)
                    IconButton("decrease.indent","提升一级") { desk.adjustBookmark(node.id,.outdent) }.disabled(node.depth==0)
                    IconButton("increase.indent","降低一级") { desk.adjustBookmark(node.id,.indent) }.disabled(tree.previous(i)==nil)
                    Spacer(minLength:1)
                    IconButton("trash","删除书签，保留子项") { focused=false;desk.adjustBookmark(node.id,.remove) }
                }
            }
            if desk.pages.contains(where:\.covered) {
                Text("请先导出已遮盖的副本。").foregroundStyle(.orange).font(.caption)
            } else if clipped {
                Text("只写入新填的书签。").font(.caption).foregroundStyle(Color.dim)
            } else if desk.pages.contains(where:{ $0.hiddenBookmarks>0 }) {
                Text("部分标题或跳转不受支持，请核对列表。").foregroundStyle(.orange).font(.caption)
            }
            Divider()
            if tree.rows.count>8 || !query.isEmpty {
                TextField("查找书签",text:$query).textFieldStyle(.roundedBorder)
            }
            items(tree,node)
        }
        .onChange(of:page.id,initial:true) { _,_ in adding=false;editing=false;draft=node?.mark.title ?? "" }
        .onChange(of:node?.id) { _,_ in if !adding { draft=node?.mark.title ?? "";editing=false } }
        .onChange(of:node?.mark.title) { _,value in
            if !adding,Chapters.title(draft) != (value ?? "") { draft=value ?? "";editing=false }
        }
        .onChange(of:focused) { _,value in
            if !value { adding=false;editing=false;draft=node?.mark.title ?? "" }
        }
    }
    private func items(_ tree:BookmarkTree,_ node:BookmarkTree.Row?) -> some View {
        LazyVStack(alignment:.leading,spacing:3) {
            ForEach(query.isEmpty ? tree.rows:tree.rows.filter { $0.mark.title.localizedCaseInsensitiveContains(query) }) { item in
                let active=node?.id==item.id && !adding
                Button { choose(item) } label:{
                    HStack(spacing:5) {
                        Image(systemName:item.mark.destination==nil ? "folder":"bookmark.fill")
                            .font(.system(size:11)).foregroundStyle(.orange)
                        Text(item.mark.title).lineLimit(1).fontWeight(item.depth==0 ? .medium:.regular)
                        Spacer(minLength:1)
                        Text("\(item.page+1)").font(.caption).monospacedDigit()
                    }.padding(.leading,CGFloat(min(5,item.depth)*11)).padding(6)
                        .foregroundStyle(active ? Color.linkInk:Color.ink)
                        .background(active ? Color.linkInk.opacity(0.09):.clear,in:RoundedRectangle(cornerRadius:6))
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).help(item.mark.title)
                    .accessibilityLabel("\(item.mark.title) · 第 \(item.depth+1) 级 · 第 \(item.page+1) 页")
            }
        }
    }
}
