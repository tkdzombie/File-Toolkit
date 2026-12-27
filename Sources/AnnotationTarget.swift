import PDFKit

/// Coordinates here are in unmodified PDF user space, unlike the selection in
/// the preview. The native writer requires a unique match in the source page.
struct AnnotationTarget:Equatable {
    let kind:String
    let bounds:CGRect
    let contents:String
    private let visible:RenderRequest

    init?(_ note:PDFAnnotation,kind:String,on page:Sheet) {
        let flags=(note.value(forAnnotationKey:.flags) as? NSNumber)?.intValue ?? 0
        guard flags & (1|2|32|64|128|512)==0, note.shouldDisplay,
              kind=="Text" || NoteKind.markups.contains(where:{ $0.subtype==kind }),
              !note.bounds.isEmpty,(note.contents?.utf8.count ?? 0)<=1_048_576 else { return nil }
        self.kind=kind
        bounds=note.bounds
        contents=note.contents ?? ""
        visible=RenderRequest(pages:[page])
    }
    func matches(_ page:Sheet) -> Bool { !page.covered && visible==RenderRequest(pages:[page]) }

    func apply(to pages:[Sheet],at row:Int,text:String?,file:URL) throws -> [Sheet] {
        guard pages.indices.contains(row),matches(pages[row]) else { throw DeskError("页面已改变，请重新选择。") }
        let page=pages[row]
        if let text {
            if let issue=CommentDraft.validate(text) { throw DeskError(issue) }
            guard kind != "Text" || !text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty
            else { throw DeskError("请填写便笺内容。") }
        }
        let source=page.source
        let original=try InputSnapshot(pages)
        guard let previous=try FileStamp(source) else { throw DeskError("源文件不可用。") }
        let doc=try PDFEngine.openPDF(source)
        guard !doc.isEncrypted,doc.allowsCommenting,let before=doc.page(at:page.index)
        else { throw DeskError("这份 PDF 不允许修改批注。") }
        try FormDraft.checkSignatures(doc)
        let scratch=try Scratch()
        defer { scratch.clean() }
        let plan=scratch.url("changes")
        let action=text==nil ? "delete" : "edit"
        let replacement=text ?? ""
        var bytes=Data("\(page.index) \(kind) \(action) \(bounds.minX) \(bounds.minY) \(bounds.maxX) \(bounds.maxY) \(contents.utf8.count) \(replacement.utf8.count)\n".utf8)
        bytes.append(contentsOf:contents.utf8)
        bytes.append(contentsOf:replacement.utf8)
        try bytes.write(to:plan,options:.withoutOverwriting)
        do { try LocalPDF.run(["revise",source.path,plan.path,file.path],helper:.composer,strict:true) }
        catch let error as CancellationError { throw error }
        catch { throw DeskError("无法单独修改此批注。请检查是否有回复、锁定或重叠的批注。") }
        let pdf=try PDFEngine.openPDF(file)
        guard pdf.pageCount==doc.pageCount,let after=pdf.page(at:page.index),let stamp=try FileStamp(file) else {
            throw DeskError("批注写入后无法读取，未应用修改。")
        }
        func visibleCount(_ p:PDFPage) -> Int { p.annotations.filter { $0.type != "Popup" }.count }
        guard visibleCount(after)==visibleCount(before)-(text==nil ? 1 : 0),
              text==nil || after.annotations.contains(where: {
                  $0.type==kind && $0.bounds==bounds && ($0.contents ?? "")==replacement && ($0.userName ?? "").isEmpty
              }) else { throw DeskError("无法确认批注修改结果，已保留原稿。") }
        try Task.checkCancellation()
        try original.validate()
        return pages.enumerated().map { i,other in
            // Duplicate pages can have independent notes. Leave the unedited
            // occurrence on its previous file even though page indices match.
            guard other.source==source, i==row || other.index != page.index else { return other }
            return other.revisedSource(file,stamp:stamp,previous:previous,changed:i==row)
        }
    }
}

struct ImportedDraft:Identifiable {
    let id=UUID()
    let entry:Excerpt
    var issue:String?
}

extension Desk {
    func editImported(_ entry:Excerpt) {
        guard activeDraft==nil,tool == .highlights,busy==nil,let current,entry.id.page==current.id,
              entry.target?.matches(current)==true else { return }
        importedDraft=ImportedDraft(entry:entry)
    }

    func updateImported(_ entry:Excerpt,text:String?,draftID:UUID?=nil) {
        guard busy==nil,tool == .highlights,let current,entry.id.page==current.id,activeDraft==draftID,
              let target=entry.target,target.matches(current),
              draftID==nil || importedDraft?.entry.id==entry.id else { return }
        let file=temp.appendingPathComponent(UUID().uuidString+".pdf")
        let original=pages, row=index
        importedDraft?.issue=nil
        busy=text==nil ? "正在移除批注…" : "正在保存批注…"
        Task {
            var adopted=false
            defer {
                if !adopted { try? FileManager.default.removeItem(at:file) }
                busy=nil
            }
            do {
                let next=try await background {
                    try FileManager.default.createDirectory(at:file.deletingLastPathComponent(),
                                                           withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
                    return try target.apply(to:original,at:row,text:text,file:file)
                }
                guard tool == .highlights,self.current?.id==current.id,activeDraft==draftID,
                      RenderRequest(pages:pages)==RenderRequest(pages:original) else { return }
                importedDraft=nil
                checkpoint()
                if let anchor=original.firstIndex(where:{ $0.id==rangeAnchor }) { rangeAnchor=next[anchor].id }
                pages=next
                selected=next[row].id
                adopted=true
                if text != nil {
                    var revised=entry
                    revised.id=Excerpt.Key(page:next[row].id,position:entry.id.position)
                    revised.comment=text ?? ""
                    revised.author=""
                    revised.target=nil
                    excerptFocus=revised
                }
                toast(text==nil ? "已移除批注 · ⌘Z 撤销" : "已修改批注 · ⌘Z 撤销")
            } catch is CancellationError { toast("已停止") }
            catch {
                if let draftID,importedDraft?.id==draftID { importedDraft?.issue=error.localizedDescription }
                else { self.error=error.localizedDescription }
            }
        }
    }
}
