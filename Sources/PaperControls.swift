import SwiftUI

enum PaperMeasure {
    static func parse(_ text:String) -> CGFloat? {
        let value = text.trimmingCharacters(in:.whitespacesAndNewlines)
            .folding(options:.widthInsensitive,locale:Locale(identifier:"zh_Hans"))
            .replacingOccurrences(of:",",with:".")
        let parts = value.split(separator:".",omittingEmptySubsequences:false)
        guard value.count <= 12, parts.count <= 2, parts.count == 1 || parts[1].count <= 2,
              value.allSatisfy({ $0 == "." || ($0.isASCII && $0.isNumber) }),
              let number = Double(value), number.isFinite else { return nil }
        return CGFloat(number)
    }
    static func number(_ n:CGFloat) -> String {
        Double(n).formatted(.number.locale(Locale(identifier:"en_US_POSIX")).grouping(.never).precision(.fractionLength(0...2)))
    }
    static func label(_ mm:CGSize) -> String { number(mm.width) + " × " + number(mm.height) + " mm" }
    static func summary(_ mm:CGSize) -> String {
        for paper in LayoutPaper.allCases {
            let p = paper.millimetres
            let size = mm.width > mm.height ? CGSize(width:p.height,height:p.width):p
            if abs(size.width-mm.width) < 0.1 && abs(size.height-mm.height) < 0.1 {
                return paper.rawValue + " · " + label(size)
            }
        }
        return label(mm)
    }
}

private struct PaperValue:View {
    let label:String
    @Binding var value:CGFloat
    @LocalState private var draft:String?
    @FocusState private var focused:Bool
    var body:some View {
        TextField(label,text:Binding(get:{ draft ?? PaperMeasure.number(value) },set:{ raw in
            draft = raw
            value = PaperMeasure.parse(raw) ?? 0
        })).focused($focused).monospacedDigit().accessibilityLabel(label+"（毫米）")
            .onChange(of:value) { _,new in
                if let draft, (PaperMeasure.parse(draft) ?? 0) != new { self.draft = nil }
            }
            .onChange(of:focused) { _,active in
                if !active, value > 0 { draft = nil }
            }
    }
}

struct PaperControls:View {
    @Binding var layout:LayoutOptions
    private var paper:Binding<LayoutPaper?> {
        Binding(get:{ layout.customMM == nil ? layout.paper:nil },set:{ new in
            if let new { layout.paper = new; layout.customMM = nil }
            else if layout.customMM == nil {
                let mm = layout.paper.millimetres
                let wide = layout.orientation.map { $0 == .landscape } ?? (layout.pattern.grid.x > layout.pattern.grid.y)
                layout.customMM = wide ? CGSize(width:mm.height,height:mm.width):mm
            }
        })
    }
    private func component(_ field:WritableKeyPath<CGSize,CGFloat>) -> Binding<CGFloat> {
        Binding(get:{ layout.customMM?[keyPath:field] ?? 0 },set:{ layout.customMM?[keyPath:field] = $0 })
    }
    var body:some View {
        Picker("纸张",selection:paper) {
            ForEach(LayoutPaper.allCases,id:\.self) { kind in
                Text(kind.rawValue + " · " + PaperMeasure.label(kind.millimetres)).tag(Optional(kind))
            }
            Divider()
            Text("自定义（毫米）").tag(nil as LayoutPaper?)
        }.labelsHidden().frame(maxWidth:.infinity)
        if let mm = layout.customMM {
            HStack(spacing:6) {
                PaperValue(label:"宽",value:component(\.width))
                Text("×").foregroundStyle(Color.dim)
                PaperValue(label:"高",value:component(\.height))
                Button {
                    layout.customMM = CGSize(width:mm.height,height:mm.width)
                } label: { Image(systemName:"arrow.left.arrow.right") }
                    .help("交换宽高").accessibilityLabel("交换宽高")
                    .disabled(mm.width <= 0 || mm.height <= 0)
            }
        } else {
            Picker("纸张方向",selection:$layout.orientation) {
                Text("自动").tag(nil as SheetOrientation?)
                Text("纵向").tag(Optional(SheetOrientation.portrait))
                Text("横向").tag(Optional(SheetOrientation.landscape))
            }.labelsHidden().pickerStyle(.segmented)
                .help(layout.pattern == .fit ? "自动跟随每一页的方向":"自动按排版选择方向")
        }
        if let message = layout.problem { Text(message).font(.callout).foregroundStyle(.red).fixedSize(horizontal:false,vertical:true) }
    }
}

struct DocumentShortcuts:View {
    @EnvironmentObject var desk:Desk
    let page:Sheet
    let tool:Tool
    @LocalState private var size:CGSize?
    private var actions:[Tool] {
        if tool == .word { return [.edit,.layout,.mark,.protect] }
        if tool == .photo { return [.layout,.mark] }
        return [.edit,.layout]
    }
    var body:some View {
        VStack(alignment:.leading,spacing:9) {
            HStack {
                let source = desk.original(page).pathExtension.uppercased()
                if tool == .word && source != "PDF" && !source.isEmpty {
                    Text(source + " → PDF").fontWeight(.medium).lineLimit(1)
                    Spacer(minLength:3)
                }
                if let size {
                    Text(PaperMeasure.summary(size)).foregroundStyle(Color.dim).monospacedDigit()
                        .lineLimit(1).help(PaperMeasure.label(size))
                }
            }.font(.callout).minimumScaleFactor(0.85).frame(height:17)
                .task(id:ContentSession.Key(page)) {
                    size = nil
                    let dim = await Task.detached(priority:.utility) { try? PDFEngine.dimensions(page) }.value
                    guard !Task.isCancelled, let dim else { return }
                    size = CGSize(width:dim.width*25.4/72,height:dim.height*25.4/72)
                }
            if let engine = page.wordEngine, let count = page.sourcePageCount {
                if engine == .microsoft {
                    Label("Microsoft Word · 原稿 \(count) 页",systemImage:"checkmark.circle")
                        .font(.caption).foregroundStyle(Color.dim)
                } else {
                    Label("LibreOffice 排版，请核对分页",systemImage:"exclamationmark.triangle")
                        .font(.caption).foregroundStyle(Color.dim).fixedSize(horizontal:false, vertical:true)
                }
            }
            ForEach(actions) { action in
                Button {
                    if action == .layout { desk.sizePages() }
                    else if action == .mark || action == .protect { desk.openDelivery(enabling:action) }
                    else { desk.quickAction(action) }
                } label: {
                    HStack(spacing:8) {
                        Image(systemName:action == .layout ? "arrow.up.left.and.arrow.down.right":action.symbol)
                            .foregroundStyle(action.color).frame(width:19)
                        Text(action == .layout ? "调整纸张":action.title)
                        Spacer()
                        Image(systemName:"chevron.right").font(.caption.weight(.medium)).foregroundStyle(Color.dim)
                    }.frame(maxWidth:.infinity)
                }.controlSize(.large).help(action == .layout ? "按纸张尺寸等比缩放":action.detail)
            }
        }
    }
}
