import AppKit
import PDFKit

struct FormDraft: Identifiable {
    struct Field: Identifiable {
        enum Kind { case text, check, menu, radio }
        var id: String { name }
        let name: String
        let label: String
        let page: Int
        let kind: Kind
        let multiline: Bool
        let maximum: Int
        var choices: [String]
        var titles: [String]
    }
    let id = UUID()
    let pages: [Sheet]
    let fields: [Field]
    let original: [String:String]
    var values: [String:String]

    static func complete(_ sheets:[Sheet]) -> Bool {
        guard let first = sheets.first, first.source.pathExtension.lowercased() == "pdf" else { return false }
        return sheets.enumerated().allSatisfy { i,p in
            p.index == i && p.source == first.source && p.turns == 0 && !p.hasCrop && p.notes.isEmpty && p.parentSource == nil
        }
    }
    private static func document(_ sheets:[Sheet]) throws -> PDFDocument {
        guard complete(sheets), let source = sheets.first?.source,
              let doc = PDFDocument(url:source), doc.pageCount == sheets.count,
              !doc.isLocked, !doc.isEncrypted, doc.allowsFormFieldEntry, doc.allowsDocumentChanges else {
            throw DeskError("需要一份完整、允许填写并且未加密的 PDF 表单。")
        }
        try checkSignatures(doc)
        return doc
    }
    static func checkSignatures(_ doc:PDFDocument) throws {
        if let catalog = doc.documentRef?.catalog {
            var fields: CGPDFDictionaryRef?
            var xfa: CGPDFObjectRef?
            if CGPDFDictionaryGetDictionary(catalog,"AcroForm",&fields), let fields,
               CGPDFDictionaryGetObject(fields,"XFA",&xfa) {
                throw DeskError("暂不支持动态 XFA 表单。")
            }
            // PDFKit can omit /V from the public annotation when it cannot
            // interpret a signature dictionary. Do not rewrite it in that case.
            if let fields {
                var seen = Set<CGPDFDictionaryRef>()
                func inspect(_ dictionary: CGPDFDictionaryRef, key: String, signing:Bool, depth:Int) throws {
                    guard depth < 64 else { throw DeskError("表单结构异常。") }
                    var children:CGPDFArrayRef?
                    guard CGPDFDictionaryGetArray(dictionary,key,&children), let children else { return }
                    for i in 0..<CGPDFArrayGetCount(children) {
                        var field:CGPDFDictionaryRef?
                        guard CGPDFArrayGetDictionary(children,i,&field), let field, seen.insert(field).inserted else { continue }
                        var kind: UnsafePointer<CChar>?
                        var value: CGPDFObjectRef?
                        let signature = signing || (CGPDFDictionaryGetName(field,"FT",&kind) && kind.map { String(cString:$0) } == "Sig")
                        if signature && CGPDFDictionaryGetObject(field,"V",&value), let value, CGPDFObjectGetType(value) != .null {
                            throw DeskError("表单含有数字签名，请使用未签署的副本。")
                        }
                        try inspect(field,key:"Kids",signing:signature,depth:depth+1)
                    }
                }
                try inspect(fields,key:"Fields",signing:false,depth:0)
            }
            var perms: CGPDFDictionaryRef?
            var signature: CGPDFObjectRef?
            if CGPDFDictionaryGetDictionary(catalog,"Perms",&perms), let perms,
               CGPDFDictionaryGetObject(perms,"DocMDP",&signature) {
                throw DeskError("文档已认证，请使用未签署的表单。")
            }
        }
    }
    private static func editable(_ a:PDFAnnotation) throws -> Bool {
        guard a.type == "Widget" else { return false }
        if a.widgetFieldType == .signature {
            if a.value(forAnnotationKey:.widgetValue) != nil { throw DeskError("此表单已签署，请使用未签名的原件。") }
            return false
        }
        return !a.isReadOnly && !a.isPasswordField && a.shouldDisplay && a.fieldName?.isEmpty == false
    }
    static func read(_ sheets:[Sheet]) throws -> Self {
        let snapshot = try InputSnapshot(sheets)
        let doc = try document(sheets)
        var fields = [Field](), indices = [String:Int](), values = [String:String]()
        for i in 0..<doc.pageCount {
            try Task.checkCancellation()
            guard let page = doc.page(at:i) else { throw DeskError("表单第 \(i+1) 页缺失。") }
            for a in page.annotations {
                guard try editable(a), let key = a.fieldName else { continue }
                let label = (a.value(forAnnotationKey:.widgetTextLabelUI) as? String).flatMap { $0.isEmpty ? nil : $0 } ?? key
                let flags = (a.value(forAnnotationKey:.widgetFieldFlags) as? NSNumber)?.intValue ?? 0
                var choices = [String](), titles = [String]()
                var value = a.widgetStringValue ?? ""
                let type:Field.Kind
                switch a.widgetFieldType {
                case .text:
                    guard flags & (1 << 20) == 0 else { continue } // file selection field
                    type = .text
                case .choice:
                    guard flags & (1 << 21) == 0, let list = a.choices, !list.isEmpty else { continue }
                    type = .menu
                    titles = list
                    choices = a.values?.count == list.count ? (a.values ?? list) : list
                    if !choices.contains(value), let index = list.firstIndex(of:value) { value = choices[index] }
                case .button:
                    guard a.widgetControlType == .radioButtonControl || a.widgetControlType == .checkBoxControl else { continue }
                    type = a.widgetControlType == .radioButtonControl ? .radio : .check
                    let state = a.buttonWidgetStateString
                    guard !state.isEmpty, state != "Off" else { continue }
                    choices = [state]
                    titles = [state]
                    value = a.buttonWidgetState == .onState ? state : "Off"
                default: continue
                }
                if let index = indices[key] {
                    guard fields[index].kind == type else { throw DeskError("表单字段同名且类型不一致。") }
                    if type == .radio || type == .check {
                        if let state = choices.first, !fields[index].choices.contains(state) {
                            if type == .check { throw DeskError("暂不支持同名多选组合。") }
                            fields[index].choices.append(state)
                            fields[index].titles.append(state)
                        }
                        if value != "Off" { values[key] = value }
                    }
                    continue
                }
                indices[key] = fields.count
                fields.append(Field(name:key,label:label,page:i,kind:type,multiline:a.isMultiline,
                                    maximum:a.maximumLength,choices:choices,titles:titles))
                values[key] = value
            }
        }
        guard !fields.isEmpty else { throw DeskError("未找到支持的交互字段。普通文档可使用“填写签名”。") }
        try snapshot.validate()
        return Self(pages:sheets,fields:fields,original:values,values:values)
    }

    var issue: String? {
        for field in fields {
            guard let value = values[field.name] else { return "字段缺少数值。" }
            if value == original[field.name] { continue }
            if field.kind == .text {
                if field.maximum > 0 && value.utf16.count > field.maximum { return "“\(field.label)”超过 \(field.maximum) 字限制。" }
                if !field.multiline && value.contains(where:\.isNewline) { return "“\(field.label)”只能输入一行。" }
                if value.utf8.count > 1_000_000 || value.contains("\0") { return "请检查“\(field.label)”输入的内容。" }
            } else if !(field.kind == .check && value == "Off") && !field.choices.contains(value) {
                return "请选择“\(field.label)”中的选项。"
            }
        }
        return nil
    }

    @discardableResult private func populate(_ document:PDFDocument, only:Int? = nil) throws -> String {
        let changes = values.filter { original[$0.key] != $0.value }
        var plan = ""
        let indices = only.map { [$0] } ?? Array(0..<document.pageCount)
        for i in indices {
            try Task.checkCancellation()
            guard let page = document.page(at:i) else { throw DeskError("缺少表单页。") }
            for (n,widget) in page.annotations.filter({ $0.type == "Widget" }).enumerated() {
                guard try Self.editable(widget), let name = widget.fieldName, let v = changes[name] else { continue }
                if widget.widgetFieldType == .button {
                    let selected = v == widget.buttonWidgetStateString
                    plan += "\(i) \(n) \(selected ? 1 : 0)\n"
                    if only != nil { widget.buttonWidgetState = selected ? .onState : .offState }
                } else {
                    plan += "\(i) \(n) -1\n"
                    widget.widgetStringValue = v
                }
            }
        }
        return plan
    }
    func preview(_ index:Int) throws -> NSImage {
        let pdf = try Self.document(pages)
        try populate(pdf,only:index)
        guard let page = pdf.page(at:index) else { throw DeskError("缺少表单页。") }
        defer { withExtendedLifetime(pdf) {} }
        return page.thumbnail(of:CGSize(width:1600,height:1900),for:.cropBox)
    }

    func write(to target:URL) throws {
        if let issue { throw DeskError(issue) }
        let snapshot = try InputSnapshot(pages)
        let doc = try Self.document(pages)
        let plan = try populate(doc)
        guard !plan.isEmpty, let source = pages.first?.source else { throw DeskError("请先填写表单。") }
        let scratch = try Scratch()
        defer { scratch.clean() }
        let raw = scratch.url("appearance.pdf")
        let painted = scratch.url("checked.pdf")
        let manifest = scratch.url("fields.txt")
        try plan.write(to:manifest,atomically:true,encoding:.utf8)
        guard try FileStamp(target) == nil, doc.write(to:raw) else { throw DeskError("无法生成表单副本。") }
        try LocalPDF.run([raw.path,painted.path],generatedForm:true)
        try LocalPDF.run(["form",source.path,painted.path,manifest.path,target.path],helper:.composer)
        try LocalPDF.run(["--check",target.path],strict:true)
        let reread = try Self.read(PDFEngine.load(target))
        guard reread.pages.count == pages.count && reread.values == values else { throw DeskError("表单保存后字段发生变化，未应用填写。") }
        try snapshot.validate()
    }
    static func flatten(_ source:URL,to target:URL) throws {
        let sheets = try PDFEngine.load(source)
        _ = try read(sheets)
        let original = try document(sheets)
        let scratch = try Scratch()
        defer { scratch.clean() }
        let flattened = scratch.url("fixed.pdf")
        // Widgets without a prebuilt appearance (e.g. read-only fields) must
        // be drawn too. Merely removing the AcroForm tree loses those values.
        guard original.write(to:flattened,withOptions:[.burnInAnnotationsOption:true]) else {
            throw DeskError("无法固定表单外观。")
        }
        // PDFKit removes the annotations, but may leave a detached AcroForm
        // tree with copies of all values. Keep only the rendered pages.
        let pagesOnly = scratch.url("only-pages.pdf")
        try LocalPDF.run(["--empty","--pages",flattened.path,"1-z","--",pagesOnly.path],generatedForm:true)
        try ChineseText.finish(pagesOnly,to:target)
        try LocalPDF.run(["--check",target.path],strict:true)
        guard let final = PDFDocument(url:target), final.pageCount == sheets.count else { throw DeskError("无法验证固定版表单。") }
        var form: CGPDFObjectRef?
        if let catalog = final.documentRef?.catalog, CGPDFDictionaryGetObject(catalog,"AcroForm",&form) {
            throw DeskError("仍有未固定的表单字段，未保存副本。")
        }
        for index in sheets.indices {
            guard let page = final.page(at:index), !page.annotations.contains(where:{ $0.type == "Widget" }) else {
                throw DeskError("部分字段无法固化，请保留交互表单。")
            }
        }
    }
}

extension Desk {
    func openForm() {
        guard busy == nil, tool == .form, form == nil else { return }
        let sheets = pages
        formProblem = nil
        busy = "正在读取字段…"
        Task {
            defer { busy = nil }
            do { form = try await background { try FormDraft.read(sheets) } }
            catch is CancellationError { toast("已停止") }
            catch { self.error = error.localizedDescription }
        }
    }
    func applyForm(_ draft:FormDraft) {
        guard busy == nil, tool == .form, let sheet = current,
              pages.map(\.id) == draft.pages.map(\.id) else { return }
        let target = temp.appendingPathComponent(UUID().uuidString+".pdf")
        let source = original(sheet)
        formProblem = nil
        busy = "正在验证填写结果…"
        Task {
            defer { busy = nil }
            do {
                let updated = try await background {
                    let fm = FileManager.default
                    try fm.createDirectory(at:target.deletingLastPathComponent(),withIntermediateDirectories:true,
                                           attributes:[.posixPermissions:0o700])
                    let stamp = try FileStamp(source)
                    try draft.write(to:target)
                    var output = try PDFEngine.load(target)
                    let revision = try FileStamp(target)
                    for i in output.indices {
                        output[i].revision = revision
                        if let stamp { output[i].convertedFrom = (source,stamp) }
                    }
                    try Task.checkCancellation()
                    return output
                }
                acceptForm(updated,original:source)
                form = nil
            } catch is CancellationError { formProblem = "已停止，填写内容仍保留。" }
            catch { formProblem = error.localizedDescription }
        }
    }
}
