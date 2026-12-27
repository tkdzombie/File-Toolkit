import AppKit
import UniformTypeIdentifiers

struct ContentSession {
    struct Key:Equatable {
        let id:UUID
        let turns:Int
        let crop:CGRect
        let annotated:Bool
        init(_ page:Sheet) {
            id = page.id
            turns = page.turns
            crop = page.crop
            annotated = !page.notes.isEmpty
        }
    }
    let key:Key
    var layer:EditableContent?
    var problem:String?
    var selected:Int?
    var selection:EditableContent.Item? { layer?.items.first { $0.id == selected } }
}

struct TextDraft:Identifiable {
    struct Portion {
        let span:TextSpan
        let range:NSRange
    }
    let id = UUID()
    let layer:EditableContent
    let item:EditableContent.Item
    var part:Portion?
    var paragraph:ParagraphRegion?
    var anchor:Int?
    var issue:String?
    var value:String { part?.span.text ?? item.text ?? "" }
    var partial:Bool { value != item.text }
    func merged(_ input:String) -> String? {
        let fresh = input.trimmingCharacters(in:.whitespacesAndNewlines)
        guard paragraph == nil, !fresh.isEmpty, fresh.utf16.count <= 1024,
              !fresh.unicodeScalars.contains(where:CharacterSet.controlCharacters.contains) else { return nil }
        guard let part else { return fresh }
        guard let original = item.text, let range = Range(part.range,in:original),
              original[range] == part.span.text else { return nil }
        let merged = original.replacingCharacters(in:range,with:fresh)
        return merged.utf16.count <= 1024 ? merged:nil
    }
}

extension Sheet {
    /// qpdf already applied rotation when it isolated the selected page.
    /// Keep the original file identity and crop without applying the turns twice.
    func materialized(at file:URL) throws -> Sheet {
        guard let stamp = try FileStamp(file), let input = try FileStamp(source), revision?.sameContents(as:input) != false else {
            throw DeskError("文件已移动，请重新打开。")
        }
        var next = Sheet(source:file)
        next.revision = stamp
        next.parentSource = fileGroup
        next.editedIndex = originalIndex
        next.convertedFrom = convertedFrom ?? (source,input)
        next.crop = crop
        next.bookmarks=bookmarks
        next.hiddenBookmarks=hiddenBookmarks
        next.chapterEdited = chapterEdited
        return next
    }
}

extension Desk {
    var canEditSelection:Bool {
        guard let span = selectedText, current?.notes.isEmpty == true, editText == nil else { return false }
        return span.possibleParagraph || (span.boxes.count == 1 && span.text.utf16.count <= 1024 &&
                                         !span.text.contains(where:\.isNewline))
    }
    func editSelection() {
        guard canEditSelection, let span = selectedText, let page = current else { return }
        busy = "正在定位原文…"
        Task {
            defer { busy = nil }
            do {
                let draft = try await background { try PageSearch.draft(for:span,on:page) }
                guard current?.id == page.id, selection == span else { return }
                editText = draft
            } catch is CancellationError { toast("已停止") }
            catch { self.error = error.localizedDescription }
        }
    }
    func submitDraft(_ draft:TextDraft,text:String,ink:EditableContent.Ink) {
        guard editText?.id == draft.id, let merged = draft.merged(text), busy == nil else { return }
        let color:EditableContent.Ink = draft.partial ? .original : ink
        guard merged != draft.item.text || color != .original else { return }
        applyObject(draft.item,layer:draft.layer,origin:draft.part?.span,draftID:draft.id) { .text(merged,color) }
    }
    func submitParagraph(_ draft:TextDraft,edit:ParagraphEdit) {
        guard editText?.id == draft.id, let paragraph = draft.paragraph, busy == nil,
              edit != ParagraphEdit(paragraph) else { return }
        if let anchor = draft.anchor {
            guard content?.selected == anchor, let first = draft.layer.items.first(where:{ $0.id == draft.item.id }) else { return }
            applyObject(first,layer:draft.layer,draftID:draft.id) { .paragraph(paragraph,edit) }
        } else {
            applyObject(draft.item,layer:draft.layer,origin:paragraph.span,draftID:draft.id) { .paragraph(paragraph,edit) }
        }
    }
    func typesetObject(_ item:EditableContent.Item,layer:EditableContent) {
        guard let page = current, accepts(item,layer:layer), content?.selected == item.id, editText == nil,
              item.text != nil, abs(item.angle)<0.001 else { return }
        busy = "正在定位段落…"
        Task {
            defer { busy = nil }
            do {
                let region = try await background {
                    guard let map = try PageText(page) else { throw DeskError("此页无法选择原文字，请尝试单行修改。") }
                    return try map.paragraph(around:item,in:layer)
                }
                guard content?.layer === layer, content?.selected == item.id,
                      tool == .edit, current.map(ContentSession.Key.init) == ContentSession.Key(page) else { return }
                editText = TextDraft(layer:layer,item:region.item,paragraph:region,anchor:item.id)
            } catch is CancellationError { toast("已停止") }
            catch { self.error = error.localizedDescription }
        }
    }

    func inspectContent(_ page:Sheet) async {
        let key = ContentSession.Key(page)
        guard tool == .edit, current.map(ContentSession.Key.init) == key else { return }
        if content?.key == key, content?.layer != nil { return }
        content = ContentSession(key:key)
        do {
            // Page switching remains immediate. A stale result cannot replace
            // another page's selection or affect the main export's cancel button.
            let worker = Task.detached(priority:.userInitiated) { try EditableContent(page) }
            let layer = try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
            try Task.checkCancellation()
            guard tool == .edit, current.map(ContentSession.Key.init) == key else { return }
            content = ContentSession(key:key,layer:layer)
        } catch is CancellationError { return }
        catch {
            guard tool == .edit, !Task.isCancelled, current.map(ContentSession.Key.init) == key else { return }
            content = ContentSession(key:key,problem:error.localizedDescription)
        }
    }

    func accepts(_ item:EditableContent.Item,layer:EditableContent) -> Bool {
        tool == .edit && busy == nil && content?.layer === layer &&
            content?.key == current.map(ContentSession.Key.init) && layer.items.contains(item)
    }
    func editObject(_ item:EditableContent.Item,layer:EditableContent) {
        guard accepts(item,layer:layer) else { return }
        if item.text != nil {
            if item.horizontal { editText = TextDraft(layer:layer,item:item) }
            else { toast("斜排文字暂不支持改写") }
            return
        }
        guard let window else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = Tool.pictures.compactMap { UTType(filenameExtension:$0) }
        panel.prompt = "替换图片"
        panel.beginSheetModal(for:window) { [weak self] response in
            guard let self, response == .OK, let url = panel.url, self.accepts(item,layer:layer) else { return }
            self.applyObject(item,layer:layer) {
                guard let stamp = try FileStamp(url), stamp.regular, stamp.size < 150_000_000 else {
                    throw DeskError("请选择小于 150 MB 的图片。")
                }
                try ImageIntegrity.check(url,source:try Self.imageSource(url))
                let data = try Data(contentsOf:url)
                guard try stamp.sameContents(as:FileStamp(url)) else { throw DeskError("图片已改变，请重新选择。") }
                return .image(data)
            }
        }
    }
    nonisolated private static func imageSource(_ url:URL) throws -> CGImageSource {
        guard let source = CGImageSourceCreateWithURL(url as CFURL,nil) else { throw DeskError("无法打开图片。") }
        return source
    }

    func changeContent(_ change:EditableContent.Change,item:EditableContent.Item,layer:EditableContent) {
        applyObject(item,layer:layer) { change }
    }
    func submitIllustration(_ draft:PictureDraft,edit:PictureEdit) {
        guard editPicture?.id == draft.id, content?.selected == draft.item.id,
              edit != PictureEdit(), busy == nil else { return }
        applyObject(draft.item,layer:draft.layer,draftID:draft.id) { .illustration(edit) }
    }
    private func applyObject(_ object:EditableContent.Item,layer:EditableContent,origin:TextSpan? = nil,draftID:UUID? = nil,
                             prepare:@escaping @Sendable () throws -> EditableContent.Change) {
        guard let page = current, let mode = tool, activeDraft == draftID else { return }
        if let origin {
            guard origin == selectedText else { return }
        } else if !accepts(object,layer:layer) { return }
        editText?.issue = nil
        editPicture?.issue = nil
        let key = ContentSession.Key(page)
        let file = temp.appendingPathComponent(UUID().uuidString+".pdf")
        busy = "正在检查修改结果…"
        Task {
            var adopted = false
            defer {
                if !adopted { try? FileManager.default.removeItem(at:file) }
                busy = nil
            }
            do {
                let (next,session) = try await background {
                    try FileManager.default.createDirectory(at:file.deletingLastPathComponent(),
                                                           withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
                    let change = try prepare()
                    try layer.write(change,for:object.id,to:file)
                    let next = try page.materialized(at:file)
                    let content = try EditableContent(next)
                    var session = ContentSession(key:.init(next),layer:content)
                    switch change {
                    case .transform: session.selected = object.id
                    case .image,.illustration: session.selected = content.items.first(where:{$0.text == nil &&
                        object.box.insetBy(dx:-0.002,dy:-0.002).contains($0.box)})?.id
                    case .paragraph(let region,_):
                        session.selected = content.items.first(where: { $0.text != nil &&
                            region.item.box.insetBy(dx:-0.002,dy:-0.002).intersects($0.box) })?.id
                    case .text: session.selected = content.items.last(where: { $0.text != nil &&
                            object.box.insetBy(dx:-0.002,dy:-0.002).intersects($0.box) })?.id
                    case .remove: break
                    }
                    return (next,session)
                }
                guard tool == mode, current.map(ContentSession.Key.init) == key, activeDraft == draftID else { return }
                if draftID != nil { editText = nil; editPicture = nil }
                checkpoint()
                pages[index] = next
                selected = next.id
                content = mode == .edit ? session : nil
                adopted = true
            } catch is CancellationError { toast("已停止") }
            catch {
                if let draftID, editText?.id == draftID { editText?.issue = error.localizedDescription }
                else if let draftID, editPicture?.id == draftID { editPicture?.issue = error.localizedDescription }
                else { self.error = error.localizedDescription }
            }
        }
    }
}
