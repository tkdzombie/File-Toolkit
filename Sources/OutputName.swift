import SwiftUI

// Only the field and its export actions need updates for each keystroke.
// Replacing this object starts a new task, so an ending field edit cannot
// write into the next document.
@MainActor
final class OutputNames: ObservableObject {
    @Published private var drafts: [OutputName: String] = [:]
    var isEmpty: Bool { drafts.isEmpty }
    subscript(name: OutputName) -> String? {
        get { drafts[name] }
        set {
            if drafts[name] != newValue { drafts[name] = newValue }
        }
    }
}

struct ValidOutputName: ViewModifier {
    @ObservedObject var names: OutputNames
    let name: OutputName?

    func body(content: Content) -> some View {
        content.disabled(name.map { $0.issue(names[$0]) != nil } ?? false)
    }
}

extension OutputName {
    var suffix: String { folder ? "" : "." + (suggestion as NSString).pathExtension }
    var stem: String { String(suggestion.dropLast(suffix.count)) }

    func resolved(_ draft: String?) throws -> String {
        guard let draft, draft != stem else { return suggestion }
        var value = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        if !suffix.isEmpty, value.lowercased().hasSuffix(suffix.lowercased()) {
            value = value.dropLast(suffix.count).trimmingCharacters(in: .whitespaces)
        }
        guard !value.isEmpty else { throw DeskError("请填写名称") }
        guard !value.hasPrefix("."), !value.hasSuffix("."),
              value.rangeOfCharacter(from: CharacterSet(charactersIn: "/:\\").union(.controlCharacters)) == nil
        else { throw DeskError("名称无效") }
        guard value.utf8.count + suffix.utf8.count <= 240 else { throw DeskError("名称太长") }
        return value + suffix
    }
}

// AppKit's field editor requests keyboard focus only after a deliberate click
// in a non-activating menu panel. Keep Chinese composition in that editor.
private struct NameInput: NSViewRepresentable {
    @Binding var text: String
    let label: String

    final class Field: NSTextField, NSTextFieldDelegate {
        var change: ((String) -> Void)?
        override var needsPanelToBecomeKey: Bool { true }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) {
            if let panel = window as? NSPanel, panel.becomesKeyOnlyIfNeeded { panel.makeKey() }
            super.mouseDown(with: event)
        }
        func controlTextDidChange(_ obj: Notification) { change?(stringValue) }
        func controlTextDidEndEditing(_ obj: Notification) { change?(stringValue) }
    }

    func makeNSView(context: Context) -> Field {
        let field = Field()
        field.delegate = field
        field.usesSingleLineMode = true
        field.lineBreakMode = .byTruncatingMiddle
        field.bezelStyle = .roundedBezel
        field.font = .systemFont(ofSize: 13)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }
    func updateNSView(_ field: Field, context: Context) {
        field.setAccessibilityLabel(label)
        field.change = { text = $0 }
        if field.currentEditor() == nil && field.stringValue != text { field.stringValue = text }
    }
    static func dismantleNSView(_ field: Field, coordinator: ()) {
        field.change = nil
        field.delegate = nil
    }
}

struct OutputNameRow: View {
    @ObservedObject var names: OutputNames
    let name: OutputName
    var body: some View {
        let label = name.folder ? "文件夹" : "文件名"
        let draft = names[name]
        let issue = name.issue(draft)
        HStack(spacing: 6) {
            Text(issue ?? label).foregroundStyle(issue == nil ? Color.dim : .red).fixedSize()
            NameInput(text: Binding(get: { names[name] ?? name.stem }, set: { names[name] = $0 }),
                      label: label).id(name).frame(maxWidth: .infinity, minHeight: 24)
            if !name.folder { Text(name.suffix).foregroundStyle(Color.dim).fixedSize() }
        }.font(.system(size: 12)).help("直接改名，重名时自动编号")
    }
}

extension OutputName {
    func issue(_ draft: String?) -> String? {
        do { _ = try resolved(draft); return nil }
        catch { return error.localizedDescription }
    }
}
