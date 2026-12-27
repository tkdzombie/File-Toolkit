import SwiftUI

struct CommentDraft:Identifiable {
    let id = UUID()
    let page:Sheet
    let item:PageNote
    let quote:String
    var revising:Bool { page.notes.contains { $0.id==item.id } }
    static func validate(_ text:String) -> String? {
        if text.contains("\0") { return "备注包含无效字符。" }
        if text.utf8.count>16_384 { return "备注过长，请精简后保存。" }
        return nil
    }
}

extension Desk {
    func commentSelection() {
        guard let span=selectedText, let current, activeDraft==nil else { return }
        let item=span.markup(.highlight,crop:current.crop)
        commentDraft=CommentDraft(page:current,item:item,quote:span.text)
    }

    func editComment(_ item:PageNote) {
        guard busy==nil, activeDraft==nil, let current, current.notes.contains(item), item.kind.isMarkup else { return }
        commentDraft=CommentDraft(page:current,item:item,quote:"")
    }

    func saveComment(_ draft:CommentDraft,kind:NoteKind,color:NoteColor,text:String) -> String? {
        guard let current, busy==nil, kind.isMarkup, draft.id==commentDraft?.id,
              draft.page.id==current.id,draft.page.source==current.source,draft.page.notes==current.notes,
              draft.page.turns==current.turns,draft.page.crop==current.crop else { return "页面已改变，请重新选择。" }
        if let warning=CommentDraft.validate(text) { return warning }
        do { _ = try InputSnapshot([current]) }
        catch { return error.localizedDescription }
        var item=draft.item
        item.kind=kind
        item.color=color
        item.comment=text.trimmingCharacters(in:.whitespacesAndNewlines)
        applyNote(item,on:current.id)
        commentDraft=nil
        toast("已保存批注 · ⌘Z 撤销")
        return nil
    }
}

struct CommentEditor:View {
    @EnvironmentObject private var desk:Desk
    let draft:CommentDraft
    @LocalState private var text:String
    @LocalState private var kind:NoteKind
    @LocalState private var color:NoteColor
    @LocalState private var error:String?

    init(draft:CommentDraft) {
        self.draft=draft
        _text=LocalState(initialValue:draft.item.comment)
        _kind=LocalState(initialValue:draft.item.kind)
        _color=LocalState(initialValue:draft.item.color)
    }
    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            HStack {
                Text(draft.revising ? "编辑批注" : "添加批注").font(.title2.bold())
                Spacer()
                ReviewColors(choice:$color)
            }
            if !draft.quote.isEmpty {
                HStack(spacing:10) {
                    RoundedRectangle(cornerRadius:2).fill(Color(nsColor:color.value)).frame(width:3)
                    Text(draft.quote).font(.callout).foregroundStyle(Color.dim).lineLimit(3)
                }.fixedSize(horizontal:false,vertical:true)
            }
            Picker("标记",selection:$kind) {
                ForEach(NoteKind.markups,id:\.self) { Text($0.rawValue).tag($0) }
            }.labelsHidden().pickerStyle(.segmented).onChange(of:kind) { old,new in
                if color==old.defaultColor { color=new.defaultColor }
            }
            CommentField(text:$text)
            if let message=error ?? CommentDraft.validate(text) {
                Text(message).font(.callout).foregroundStyle(.red)
            } else if !text.isEmpty && (desk.pages.contains(where:\.covered) || desk.options.delivery.style.imageOnly ||
                !draft.page.crop.insetBy(dx:-1e-9,dy:-1e-9).contains(draft.item.box)) {
                Text("遮盖、扫描版或裁掉部分标记时，导出 PDF 会省略备注。").font(.caption).foregroundStyle(Color.dim)
            }
            HStack {
                Spacer()
                Button("取消") { desk.commentDraft=nil }.keyboardShortcut(.cancelAction)
                Button("保存") {
                    error=desk.saveComment(draft,kind:kind,color:color,text:text)
                }.keyboardShortcut(.return,modifiers:.command)
                    .buttonStyle(.borderedProminent).disabled(CommentDraft.validate(text) != nil)
                    .help("保存批注 ⌘↩")
            }.controlSize(.large)
        }.padding(22).frame(width:414).background(Color.paperBG)
            .onChange(of:text) { error=nil }
    }
}

private struct CommentField:View {
    @Binding var text:String
    var required=false
    @FocusState private var focus:Bool
    var body:some View {
        ZStack(alignment:.topLeading) {
            TextEditor(text:$text).scrollContentBackground(.hidden).font(.body)
                .accessibilityLabel("备注").focused($focus).padding(8)
            if text.isEmpty {
                Text(required ? "便笺内容" : "备注（选填）").foregroundStyle(.secondary).padding(13).allowsHitTesting(false)
            }
        }
        .frame(height:116).background(Color.pale,in:RoundedRectangle(cornerRadius:9))
        .overlay(RoundedRectangle(cornerRadius:9).strokeBorder(Color.line))
        .onAppear { focus=true }
    }
}

struct ImportedCommentEditor:View {
    @EnvironmentObject private var desk:Desk
    let draft:ImportedDraft
    @LocalState private var text:String
    private var required:Bool { draft.entry.target?.kind=="Text" }
    private var trimmed:String { text.trimmingCharacters(in:.whitespacesAndNewlines) }
    init(draft:ImportedDraft) {
        self.draft=draft
        _text=LocalState(initialValue:draft.entry.target?.contents ?? draft.entry.comment)
    }
    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            Text("编辑\(draft.entry.title)").font(.title2.bold())
            if !draft.entry.quote.isEmpty {
                Text(verbatim:draft.entry.quote).font(.callout).foregroundStyle(Color.dim).lineLimit(3)
            }
            CommentField(text:$text,required:required)
            if let issue=CommentDraft.validate(trimmed) ?? desk.importedDraft?.issue {
                Text(issue).font(.callout).foregroundStyle(.red)
            } else {
                Text("在副本中保存为纯文本，不沿用原署名。").font(.caption).foregroundStyle(Color.dim)
            }
            HStack {
                Spacer()
                if desk.busy != nil { ProgressView().controlSize(.small) }
                Button("取消") { desk.importedDraft=nil }.keyboardShortcut(.cancelAction)
                Button("保存") { desk.updateImported(draft.entry,text:trimmed,draftID:draft.id) }
                    .keyboardShortcut(.return,modifiers:.command).buttonStyle(.borderedProminent)
                    .disabled(trimmed==draft.entry.comment || (required && trimmed.isEmpty) || CommentDraft.validate(trimmed) != nil)
                    .help("保存批注 ⌘↩")
            }.controlSize(.large)
        }.padding(22).frame(width:414).background(Color.paperBG)
            .disabled(desk.busy != nil)
            .interactiveDismissDisabled(desk.busy != nil)
            .onChange(of:text) { if desk.importedDraft?.issue != nil { desk.importedDraft?.issue=nil } }
    }
}

struct ReviewColors:View {
    @Binding var choice:NoteColor
    var body:some View {
        HStack(spacing:7) {
            ForEach(NoteColor.allCases,id:\.self) { color in
                Button { choice=color } label: {
                    Circle().fill(Color(nsColor:color.value)).frame(width:19,height:19)
                        .overlay(Circle().stroke(Color.dim.opacity(0.4),lineWidth:1))
                        .overlay(Circle().stroke(choice==color ? Color.linkInk : .clear,lineWidth:1.7).padding(-3))
                        .padding(3)
                }.buttonStyle(.plain).help(color.rawValue).accessibilityLabel(color.rawValue)
                    .accessibilityAddTraits(choice==color ? .isSelected : [])
            }
        }
    }
}
