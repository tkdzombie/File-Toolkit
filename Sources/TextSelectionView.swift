import AppKit
import SwiftUI

private actor PageTextReader {
    static let shared = PageTextReader()
    func load(_ sheet:Sheet) throws -> PageText? {
        try Task.checkCancellation()
        return try autoreleasepool { try PageText(sheet) }
    }
}

struct SelectablePreview:View {
    let page:Sheet
    @LocalState private var snapshot:(RenderRequest,PageText)?
    var body:some View {
        let key = RenderRequest(pages:[page])
        ZStack {
            if let (loaded,layer) = snapshot, loaded == key {
                TextOverlay(map:layer).id(page.id)
            }
        }
        .task(id:key) {
            snapshot = nil
            guard let map = try? await PageTextReader.shared.load(page), !Task.isCancelled else { return }
            snapshot = (key,map)
        }
    }
}

private struct TextOverlay:NSViewRepresentable {
    @EnvironmentObject var desk:Desk
    let map:PageText
    func makeNSView(context:Context) -> SelectionView {
        let view = SelectionView(map:map)
        view.setAccessibilityElement(true)
        view.setAccessibilityRole(.staticText)
        view.setAccessibilityLabel("选择 PDF 文字")
        view.setAccessibilityHelp("拖动选择，双击选词，三击选行。右键批注或遮盖。")
        return view
    }
    func updateNSView(_ view:SelectionView, context:Context) {
        view.desk = desk
        view.update(desk.selection)
    }
}

/// Only a completed gesture changes the desk. Keep intermediate geometry
/// local to the canvas, especially when the PDF has thousands of pages.
final class SelectionView:NSView {
    private let map:PageText
    weak var desk:Desk?
    private var start:CGPoint?
    private var active:TextSpan? {
        didSet { if active != oldValue { needsDisplay = true } }
    }
    override var acceptsFirstResponder:Bool { true }
    override var isFlipped:Bool { true }
    init(map:PageText) {
        self.map = map
        super.init(frame:.zero)
    }
    required init?(coder:NSCoder) { nil }
    override func resetCursorRects() { addCursorRect(visibleRect,cursor:.iBeam) }

    private func point(_ event:NSEvent) -> CGPoint {
        let p = convert(event.locationInWindow,from:nil)
        return CGPoint(x:p.x/max(bounds.width,1),y:p.y/max(bounds.height,1))
    }
    private func rect(_ box:CGRect) -> CGRect {
        let crop = map.crop
        return CGRect(x:(box.minX-crop.minX)/crop.width*bounds.width,
                      y:(box.minY-crop.minY)/crop.height*bounds.height,
                      width:box.width/crop.width*bounds.width,height:box.height/crop.height*bounds.height)
    }
    func update(_ choice:TextSpan?) {
        if start == nil { active = choice }
        setAccessibilityValue(choice?.text ?? "")
    }
    private func publish(_ span:TextSpan?) {
        start = nil
        guard let desk, desk.busy == nil, desk.canSelectText,
              span == nil || span?.page == desk.current?.id else { return }
        active = span
        if desk.selection != span { desk.selection = span }
    }
    override func draw(_ dirtyRect:NSRect) {
        guard let active, let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.setFillColor(NSColor.systemBlue.withAlphaComponent(0.24).cgColor)
        for r in active.boxes {
            let dest = rect(r)
            if dest.intersects(dirtyRect) { ctx.fill(dest) }
        }
    }

    override func mouseDown(with event:NSEvent) {
        guard desk?.busy == nil else { return }
        window?.makeFirstResponder(self)
        let p = point(event)
        if event.clickCount >= 3 { publish(map.line(at:p)) }
        else if event.clickCount == 2 { publish(map.word(at:p)) }
        else { publish(nil); start = p }
    }
    override func mouseDragged(with event:NSEvent) {
        guard let start else { return }
        autoscroll(with:event)
        active = map.drag(from:start,to:point(event))
    }
    override func mouseUp(with event:NSEvent) {
        guard let start else { return }
        publish(active == nil ? nil : map.drag(from:start,to:point(event)))
    }
    override func cancelOperation(_ sender:Any?) { publish(nil) }
    func selectPage() { publish(map.all) }

    override func menu(for event:NSEvent) -> NSMenu? {
        guard let desk, desk.busy == nil else { return nil }
        window?.makeFirstResponder(self)
        let cursor = convert(event.locationInWindow,from:nil)
        if active?.boxes.contains(where:{ rect($0).contains(cursor) }) != true {
            publish(map.word(at:point(event)))
        }
        let menu = NSMenu()
        func item(_ title:String,_ action:Selector,_ symbol:String) {
            let item = menu.addItem(withTitle:title,action:action,keyEquivalent:"")
            item.target = self
            item.image = NSImage(systemSymbolName:symbol,accessibilityDescription:title)
        }
        if desk.selectedText != nil {
            item("拷贝文字",#selector(copyWords),"doc.on.doc")
            if desk.canEditSelection { item("修改所选文字…",#selector(rewrite),"pencil") }
            item("添加批注…",#selector(comment),"text.bubble")
            for kind in NoteKind.markups {
                item(kind.rawValue,#selector(mark(_:)),kind.symbol)
                menu.items.last?.representedObject=kind.rawValue
            }
            item("遮盖（保存时转为图像 PDF）",#selector(cover),"rectangle.fill")
            if desk.selectedQuery != nil { item("查找所选文字",#selector(search),"magnifyingglass") }
            menu.addItem(.separator())
        }
        item("全选本页文字",#selector(selectWords),"text.alignleft")
        return menu
    }
    @objc private func copyWords() { desk?.copySelection() }
    @objc private func rewrite() { desk?.editSelection() }
    @objc private func comment() { desk?.commentSelection() }
    @objc private func mark(_ sender:NSMenuItem) {
        if let value=sender.representedObject as? String, let kind=NoteKind(rawValue:value) {
            desk?.markSelection(kind)
        }
    }
    @objc private func cover() { desk?.markSelection(.cover) }
    @objc private func search() { desk?.openSearch() }
    @objc private func selectWords() { selectPage() }
}

struct SelectionActions:View {
    @EnvironmentObject var desk:Desk
    var body:some View {
        HStack(spacing:0) {
            IconButton("doc.on.doc","拷贝所选文字 ⌘C") { desk.copySelection() }
            if desk.canEditSelection {
                IconButton("pencil","修改所选文字…") { desk.editSelection() }
            }
            IconButton("highlighter","高亮所选文字，右键选择线型") { desk.markSelection(.highlight) }
                .contextMenu {
                    ForEach(NoteKind.markups,id:\.self) { kind in
                        Button { desk.markSelection(kind) } label: { Label(kind.rawValue,systemImage:kind.symbol) }
                    }
                }
            IconButton("text.bubble","添加批注或划线…") { desk.commentSelection() }
            IconButton("rectangle.fill","遮盖所选文字，导出整份图像 PDF") { desk.markSelection(.cover) }
            if desk.selectedQuery != nil {
                IconButton("magnifyingglass","查找所选文字 ⌘F") { desk.openSearch() }
            }
        }.fixedSize().background(Color.paperBG,in:RoundedRectangle(cornerRadius:8))
    }
}
