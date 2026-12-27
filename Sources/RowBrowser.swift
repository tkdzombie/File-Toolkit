import SwiftUI
import AppKit

/// Reuse only the visible cells even for large CSV imports. There is no
/// web view, template evaluation or external content in this preview.
struct RowBrowser:NSViewRepresentable {
    let model:RowDisplay
    let focus:RowDisplay.Cell?
    let offset:Int
    let select:(CellSpan,Bool)->Void
    static let pageSize=128

    func makeCoordinator() -> Source { Source(model) }
    func makeNSView(context:Context) -> NSScrollView {
        let scroll=NSScrollView()
        let table=Grid()
        table.delegate=context.coordinator
        table.dataSource=context.coordinator
        table.allowsColumnReordering=false
        table.allowsColumnSelection=false
        table.allowsEmptySelection=true
        table.selectionHighlightStyle = .none
        table.rowHeight=29
        table.intercellSpacing=NSSize(width:1,height:1)
        table.usesAlternatingRowBackgroundColors=true
        table.gridStyleMask=[.solidVerticalGridLineMask]
        table.gridColor = .separatorColor
        table.columnAutoresizingStyle = .noColumnAutoresizing
        table.usesAutomaticRowHeights=false
        scroll.hasVerticalScroller=true
        scroll.hasHorizontalScroller=true
        scroll.autohidesScrollers=true
        scroll.documentView=table
        return scroll
    }

    func updateNSView(_ scroll:NSScrollView,context:Context) {
        guard let table=scroll.documentView as? Grid else { return }
        let source=context.coordinator
        let reset=table.tableColumns.isEmpty || source.model.key != model.key || offset != source.offset
        let header=model.firstIsHeader,span=model.span
        let redraw=reset || focus != source.focus || source.span != span || source.header != header
        source.model=model
        source.focus=focus
        source.span=span
        source.header=header
        source.offset=offset
        table.source=source
        table.select=select
        if reset {
            table.clearDrag()
            for col in table.tableColumns { table.removeTableColumn(col) }
            let titles=model.headers
            func add(_ id:Int,_ name:String,_ width:CGFloat) {
                let column=NSTableColumn(identifier:NSUserInterfaceItemIdentifier(String(id)))
                column.title=name
                column.minWidth=id<0 ? 34:50
                column.width=width
                column.maxWidth=id<0 ? 82:700
                column.headerToolTip=id<0 ? (model.isSource ? "点行号设为起始行":"工作表行号"):name
                table.addTableColumn(column)
            }
            add(-1,"#",model.rowCount>9999 ? 65:44)
            let end=min(offset+Self.pageSize,titles.count)
            if offset>=0,offset<end {
                func measure(_ value:String) -> Int {
                    value.unicodeScalars.prefix(32).reduce(0) { $0+($1.isASCII ? 8:13) }
                }
                for i in offset..<end {
                    var length=measure(titles[i])
                    for r in 0..<min(30,model.rowCount) where length<200 {
                        if let span,!span.rows.contains(model.rowNumber(r)) { continue }
                        let v=model.value(.init(r,i))
                        length=max(length,measure(v.display))
                    }
                    add(i,titles[i],CGFloat(max(68,min(220,22+length))))
                }
            }
            table.setAccessibilityLabel(model.isSource ? "源表，可拖选数据区域":"导出预览")
        }
        if redraw {
            table.reloadData()
            if let focus,model.contains(focus) {
                table.scrollRowToVisible(focus.row)
                let col=focus.column-offset+1
                if col>0,col<table.numberOfColumns { table.scrollColumnToVisible(col) }
            } else if reset && model.rowCount>0 {
                table.scrollRowToVisible(0)
                table.scrollColumnToVisible(0)
            }
        }
    }

    @MainActor final class Source:NSObject,NSTableViewDataSource,NSTableViewDelegate {
        var model:RowDisplay
        var focus:RowDisplay.Cell?
        var span:CellSpan?
        var header=false
        var offset=0
        init(_ display:RowDisplay) { model=display }
        func numberOfRows(in tableView:NSTableView) -> Int { model.rowCount }
        func tableView(_ tableView:NSTableView,shouldSelectRow row:Int) -> Bool { false }
        func tableView(_ tableView:NSTableView,viewFor tableColumn:NSTableColumn?,row:Int) -> NSView? {
            guard let column=tableColumn,let col=Int(column.identifier.rawValue),row>=0,row<model.rowCount else { return nil }
            let id=NSUserInterfaceItemIdentifier("sheetValue")
            let view=tableView.makeView(withIdentifier:id,owner:nil) as? ValueView ?? ValueView(frame:.zero)
            view.identifier=id
            let label=view.label
            let number=model.rowNumber(row),onRow=span?.rows.contains(number) ?? true
            var background=NSColor.clear,foreground=NSColor.labelColor
            var body:String,tip:String
            var bold=false,alignment=NSTextAlignment.left
            if col<0 {
                body=String(number)
                tip=model.isSource ? "从第 \(number) 行开始":"第 \(number) 行"
                alignment = .right
                foreground = .secondaryLabelColor
                background = NSColor.quaternaryLabelColor.withAlphaComponent(0.07)
            } else {
                let cell=RowDisplay.Cell(row,col)
                let value=model.value(cell)
                body=value.display
                tip=value.cached ? (value.kind == .missing ? "请重算后再保存":"已存计算值 · "+body):body
                if value.kind == .number { alignment = .right }
                switch model.contents {
                case .source:
                    if !onRow || !(span?.columns.contains(model.columnNumber(col)) ?? true) {
                        foreground = .tertiaryLabelColor
                    } else if header && span?.rows.lowerBound==number {
                        background=NSColor.systemGreen.withAlphaComponent(0.16)
                        bold=true
                    } else if span != nil {
                        background=NSColor.controlAccentColor.withAlphaComponent(0.045)
                    }
                    if value.cached { foreground = .systemBlue }
                case .result(let sheet):
                    switch sheet.shade(row,col) {
                    case .green:background=NSColor.systemGreen.withAlphaComponent(0.18);bold=true
                    case .red:background=NSColor.systemRed.withAlphaComponent(0.17);bold=true
                    case .amber:background=NSColor.systemOrange.withAlphaComponent(0.22);bold=true
                    case .grey:foreground = .secondaryLabelColor
                    default:break
                    }
                }
                if value.kind == .missing || value.kind == .error { foreground = .systemRed;bold=true }
                if cell==focus { background=NSColor.selectedTextBackgroundColor;foreground = .textColor;bold=true }
            }
            label.alignment=alignment
            label.stringValue=body.replacingOccurrences(of:"\r",with:" ").replacingOccurrences(of:"\n",with:"  ")
            label.font=col<0 ? .monospacedDigitSystemFont(ofSize:11,weight:.medium):.systemFont(ofSize:12.5,weight:bold ? .semibold:.regular)
            label.textColor=foreground
            view.layer?.backgroundColor=background.cgColor
            view.toolTip=String(tip.prefix(1024))
            return view
        }
    }

    final class ValueView:NSTableCellView {
        let label=NSTextField(labelWithString:"")
        override init(frame:NSRect) {
            super.init(frame:frame)
            wantsLayer=true
            label.lineBreakMode = .byTruncatingTail
            label.maximumNumberOfLines=1
            label.isSelectable=false
            label.drawsBackground=false
            textField=label
            addSubview(label)
        }
        required init?(coder:NSCoder) { nil }
        override func layout() {
            super.layout()
            label.frame=NSRect(x:8,y:floor((bounds.height-17)/2),width:max(0,bounds.width-16),height:17)
        }
    }

    final class Overlay:NSView {
        override func hitTest(_ point:NSPoint) -> NSView? { nil }
        override func draw(_ dirtyRect:NSRect) {
            NSColor.controlAccentColor.withAlphaComponent(0.09).setFill()
            bounds.fill()
            NSColor.controlAccentColor.setStroke()
            let edge=NSBezierPath(rect:bounds.insetBy(dx:1,dy:1))
            edge.lineWidth=2
            edge.stroke()
        }
    }
    final class Grid:NSTableView {
        weak var source:Source?
        var select:((CellSpan,Bool)->Void)?
        private let box=Overlay()
        private var anchor:RowDisplay.Cell?
        private func point(_ event:NSEvent) -> RowDisplay.Cell? {
            let p=convert(event.locationInWindow,from:nil)
            let c=column(at:p),r=row(at:p)
            guard c>=0,r>=0 else { return nil }
            return RowDisplay.Cell(r,c==0 ? -1:c-1+(source?.offset ?? 0))
        }
        override func mouseDown(with event:NSEvent) {
            clearDrag()
            guard let source,source.model.isSource,let cell=point(event) else { super.mouseDown(with:event);return }
            window?.makeFirstResponder(self)
            if cell.column<0 {
                if let range=source.model.headerFrom(cell.row) { select?(range,true) }
            } else { anchor=cell }
        }
        override func mouseDragged(with event:NSEvent) {
            guard let a=anchor,let source else { return }
            autoscroll(with:event)
            guard let b=point(event),b.column>=0 else { return }
            let start=frameOfCell(atColumn:a.column-source.offset+1,row:a.row)
            let end=frameOfCell(atColumn:b.column-source.offset+1,row:b.row)
            box.frame=start.union(end)
            if box.superview==nil { addSubview(box,positioned:.above,relativeTo:nil) }
            box.needsDisplay=true
        }
        override func mouseUp(with event:NSEvent) {
            defer { clearDrag() }
            guard let a=anchor,let b=point(event),a != b,let area=source?.model.drag(from:a,to:b) else { return }
            select?(area,false)
        }
        func clearDrag() { anchor=nil;box.removeFromSuperview() }
    }
}
