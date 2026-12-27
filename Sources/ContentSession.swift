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
    let id = UUID()
    let layer:EditableContent
    let item:EditableContent.Item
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
        next.chapter = chapter
        next.chapterEdited = chapterEdited
        return next
    }
}

extension Desk {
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

    private func accepts(_ item:EditableContent.Item,layer:EditableContent) -> Bool {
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
    private func applyObject(_ object:EditableContent.Item,layer:EditableContent,
                             prepare:@escaping @Sendable () throws -> EditableContent.Change) {
        guard accepts(object,layer:layer), let page = current else { return }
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
                    case .image: session.selected = content.items.first(where:{$0.text == nil &&
                        object.box.insetBy(dx:-0.002,dy:-0.002).contains($0.box)})?.id
                    case .text: session.selected = content.items.last(where: { $0.text != nil &&
                            object.box.insetBy(dx:-0.002,dy:-0.002).intersects($0.box) })?.id
                    case .remove: break
                    }
                    return (next,session)
                }
                guard tool == .edit, current.map(ContentSession.Key.init) == key else { return }
                checkpoint()
                pages[index] = next
                selected = next.id
                content = session
                adopted = true
            } catch is CancellationError { toast("已停止") }
            catch { self.error = error.localizedDescription }
        }
    }
}
