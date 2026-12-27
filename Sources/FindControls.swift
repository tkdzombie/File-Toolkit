import SwiftUI

struct FindControls: View {
    @EnvironmentObject var desk: Desk
    @LocalState private var action: NoteKind = .highlight
    @LocalState private var original = true
    @FocusState private var focused: Bool
    var body: some View {
        let find = desk.find
        let mismatch = action == .rewrite && find.replacement.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty
        VStack(alignment:.leading,spacing:10) {
            HStack(spacing:6) {
                TextField("查找文字",text:$desk.find.term)
                    .focused($focused).onSubmit { if find.current == nil { desk.searchPages() } else { desk.nextHit(1) } }
                IconButton("magnifyingglass","查找 ⌘F") { desk.searchPages() }.disabled(find.needle.isEmpty)
            }
            HStack(spacing:10) {
                Toggle("区分大小写",isOn:$desk.find.exact)
                Toggle("强制 OCR",isOn:$desk.find.scan).help("根据预览图重新识别，不读取原文字层")
            }.controlSize(.regular).font(.callout)
            if find.searched {
                if find.hits.isEmpty {
                    Text("未找到匹配项").font(.callout).foregroundStyle(Color.dim)
                } else {
                    HStack(spacing:5) {
                        Text("\(find.cursor+1) / \(find.hits.count)").monospacedDigit()
                        Spacer()
                        IconButton("chevron.up","上一个 ⇧⌘G") { desk.nextHit(-1) }
                        IconButton("chevron.down","下一个 ⌘G") { desk.nextHit(1) }
                    }
                }
            }
            Divider()
            Picker("操作",selection:Binding(get:{ action.isMarkup ? NoteKind.highlight : action },set:{ action=$0 })) {
                Text("标注").tag(NoteKind.highlight)
                Text("遮盖").tag(NoteKind.cover)
                Text("替换").tag(NoteKind.rewrite)
            }.pickerStyle(.segmented).labelsHidden()
            if action.isMarkup {
                Picker("标注样式",selection:$action) {
                    ForEach(NoteKind.markups,id:\.self) { item in
                        Image(systemName:item.symbol).help(item.rawValue).accessibilityLabel(item.rawValue).tag(item)
                    }
                }.pickerStyle(.segmented).labelsHidden()
            }
            if action == .rewrite {
                TextField("替换为",text:$desk.find.replacement)
                Picker("替换方式",selection:$original) {
                    Text("改原文").tag(true)
                    Text("白底替换").tag(false)
                }.pickerStyle(.segmented).labelsHidden()
                    .help("改原文后仍可复制文字。白底替换会导出图片型 PDF。")
            }
            HStack {
                Button { desk.applyFound(action,all:false,original:original) } label: {
                    Text(action.rawValue + "此处").frame(maxWidth:.infinity)
                }
                    .disabled(action == .rewrite && find.current?.ocr == true)
                Button { desk.applyFound(action,all:true,original:original) } label: {
                    Text("全部" + action.rawValue).frame(maxWidth:.infinity)
                }
                    .disabled(action == .rewrite && find.hits.contains(where:\.ocr))
            }.disabled(find.hits.isEmpty || mismatch)
            if find.hits.contains(where:\.ocr) {
                Text("OCR 按整行标记，可能漏识或误识，不支持替换。").font(.caption).foregroundStyle(Color.dim)
            }
            if action == .cover || (action == .rewrite && !original) || desk.pages.contains(where:\.covered) {
                Text("将导出图片型 PDF，请核对每页。").font(.caption).foregroundStyle(Color.dim)
            } else if action == .rewrite {
                Text("保留文字层，长文本会缩小。").font(.caption).foregroundStyle(Color.dim)
            }
            if !desk.pages.allSatisfy(\.notes.isEmpty) {
                Button("调整标记…") { desk.changeTool(.annotate); desk.brush.kind = .move }
                    .buttonStyle(.link).font(.callout)
            }
        }.textFieldStyle(.roundedBorder).controlSize(.large)
            .task(id:desk.focusSearch) {
                // Let AppKit install the field editor after the inspector changes.
                await Task.yield()
                if !Task.isCancelled { focused = true }
            }
    }
}

struct HitOverlay: View {
    @EnvironmentObject var desk: Desk
    let page: Sheet
    var body: some View {
        let active = desk.find.current?.id
        let matches = desk.find.hits.filter { $0.page == page.id }
        let crop = page.crop
        Canvas { context, size in
            for item in matches {
                let box = item.box
                let rect = CGRect(x:(box.minX-crop.minX)/crop.width*size.width,
                                  y:(box.minY-crop.minY)/crop.height*size.height,
                                  width:box.width/crop.width*size.width,height:box.height/crop.height*size.height)
                let shape = Path(roundedRect:rect.insetBy(dx:-1.5,dy:-1),cornerRadius:1.5)
                context.fill(shape,with:.color(item.id == active ? .orange.opacity(0.35) : .yellow.opacity(0.28)))
                if item.id == active { context.stroke(shape,with:.color(.orange),lineWidth:1.5) }
            }
        }
    }
}
