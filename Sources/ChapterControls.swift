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

struct OutlineControls: View {
    @EnvironmentObject var desk: Desk
    let page: Sheet
    @LocalState private var draft = ""
    @LocalState private var editing = false
    @FocusState private var focused: Bool
    var body: some View {
        let clipped = desk.options.clipToPixels
        let current = page.exportTitle(visibleOnly:clipped)
        let links = desk.pages.enumerated().filter { $0.element.exportTitle(visibleOnly:clipped) != nil }
        VStack(alignment:.leading,spacing:12) {
            Text("第 \(desk.index+1) 页").fontWeight(.semibold)
            HStack(spacing:6) {
                TextField("输入书签标题",text:Binding(get:{ draft },set:{ text in
                    draft = text
                    desk.setChapter(text,on:page.id,continuing:editing)
                    editing = true
                })).focused($focused).onSubmit { focused = false }
                    .textFieldStyle(.roundedBorder).controlSize(.large)
                if current != nil {
                    IconButton("trash","删除本页书签") {
                        focused = false
                        desk.setChapter("",on:page.id)
                    }
                }
            }
            Button("用文件名填入") { focused = false; desk.useFileTitles() }.help("替换每份文件第一页的书签")
            if desk.pages.contains(where:\.covered) {
                Text("请先导出已遮盖的副本。").foregroundStyle(.orange).font(.caption)
            } else {
                Text(clipped ? "只写入新填的书签。" : "导出时以此列表替换原目录，仅保留一级书签。")
                    .font(.caption).foregroundStyle(Color.dim).fixedSize(horizontal:false,vertical:true)
            }
            Divider()
            LazyVStack(alignment:.leading,spacing:7) {
                ForEach(links,id:\.element.id) { i,item in
                    Button {
                        focused = false
                        desk.select(i)
                    } label: {
                        HStack {
                            Image(systemName:"bookmark.fill").foregroundStyle(.orange)
                            Text(item.chapter ?? "").lineLimit(1)
                            Spacer(minLength:2)
                            Text("\(i+1)").monospacedDigit()
                        }.padding(.vertical,4).contentShape(Rectangle())
                    }.buttonStyle(.plain).foregroundStyle(item.id == page.id ? Color.linkInk : Color.ink)
                        .help(item.chapter ?? "")
                }
            }
        }
        .onChange(of:page.id,initial:true) { _,_ in editing = false; draft = current ?? "" }
        .onChange(of:current) { _,value in
            if Chapters.title(draft) != (value ?? "") { draft = value ?? ""; editing = false }
        }
        .onChange(of:focused) { _,value in if !value { editing = false; draft = current ?? "" } }
    }
}
