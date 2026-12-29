import SwiftUI

/// Ragged TSV stays ragged. Do not create padding unless the user actually
/// enters a value beyond the last populated column of a short row.
struct GridDraft {
    private(set) var rows:[[String]]
    init(_ text:String) { rows = TextEngine.correctedRows(text) }
    var text:String { rows.map { $0.joined(separator:"\t") }.joined(separator:"\n") }
    var width:Int { rows.map(\.count).max() ?? 0 }
    var editable:Bool { (2...50).contains(width) && rows.count <= 4000 }
    enum Shift { case insert, remove }
    func canShift(_ action: Shift, row: Int, column: Int) -> Bool {
        guard rows.indices.contains(row), rows[row].indices.contains(column) else { return false }
        switch action {
        case .insert: return rows[row].count < 50
        case .remove: return rows[row].count > 1 && rows[row][column].isEmpty
        }
    }
    @discardableResult
    mutating func shift(_ action: Shift, row: Int, column: Int) -> Bool {
        guard canShift(action, row: row, column: column) else { return false }
        switch action {
        case .insert: rows[row].insert("", at: column)
        case .remove:
            rows[row].remove(at: column)
            if width < 2 { rows[row].append("") }
        }
        return true
    }
    func value(_ i:Int,_ j:Int) -> String {
        guard rows.indices.contains(i),rows[i].indices.contains(j) else { return "" }
        return rows[i][j]
    }
    mutating func edit(_ input:String,row:Int,column:Int) {
        guard rows.indices.contains(row),column >= 0,column < width else {return}
        let value = input.components(separatedBy:.newlines.union(.init(charactersIn:"\t"))).joined(separator:" ")
        if column >= rows[row].count {
            guard !value.isEmpty else { return }
            rows[row].append(contentsOf:repeatElement("",count:column+1-rows[row].count))
        }
        rows[row][column] = value
    }
    var widths:[CGFloat] {
        var result = [CGFloat](repeating:94,count:width)
        for row in rows.prefix(80) {
            for (j,cell) in row.enumerated() {
                let characters = cell.prefix(26).unicodeScalars.reduce(0) { $0 + ($1.isASCII ? 1 : 2) }
                result[j] = max(result[j],min(218,CGFloat(characters)*7.8+26))
            }
        }
        return result
    }
}

struct ProofGrid:View {
    @Binding var text:String
    let draft:GridDraft
    private struct Cell: Hashable {
        let row: Int
        let column: Int
        var name: String { OfficeWriter.column(column) + String(row + 1) }
    }
    @FocusState private var focus: Cell?
    @LocalState private var selected: Cell?
    @LocalState private var moves: [(before: String, after: String, cell: Cell)] = []

    private func shift(_ direction: GridDraft.Shift, at cell: Cell) {
        var updated = GridDraft(text)
        guard updated.shift(direction, row: cell.row, column: cell.column) else { return }
        let after = updated.text
        guard after != text else { return }
        if moves.last?.after != text { moves.removeAll() }
        if moves.count >= 16 { moves.removeFirst() }
        moves.append((text, after, cell))
        text = after
        focus = cell
    }

    private func enabled(_ direction: GridDraft.Shift) -> Bool {
        guard let selected else { return false }
        return draft.canShift(direction, row: selected.row, column: selected.column)
    }
    var body:some View {
        let widths = draft.widths
        ScrollView([.horizontal,.vertical]) {
            LazyVStack(alignment:.leading,spacing:0,pinnedViews:.sectionHeaders) {
                Section {
                    ForEach(draft.rows.indices,id:\.self) { i in
                        HStack(spacing:0) {
                            coordinate(String(i+1),width:38)
                            ForEach(widths.indices,id:\.self) { j in
                                cell(i,j,width:widths[j])
                            }
                        }
                    }
                } header: {
                    HStack(spacing:0) {
                        coordinate("",width:38)
                        ForEach(widths.indices,id:\.self) { j in
                            coordinate(OfficeWriter.column(j),width:widths[j])
                        }
                    }
                }
            }.padding(10)
        }.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
        .onChange(of:focus) { _, next in if let next { selected = next } }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            HStack(spacing: 8) {
                Text(selected?.name ?? "选中单元格").font(.callout.monospacedDigit()).foregroundStyle(Color.dim)
                Spacer(minLength: 0)
                Button("补空格") { if let selected { shift(.insert, at: selected) } }
                    .disabled(!enabled(.insert)).help("插入空白单元格，本行后面的内容向右移")
                Button("左移") { if let selected { shift(.remove, at: selected) } }
                    .disabled(!enabled(.remove)).help("移除所选的空白单元格，后面的内容向左移")
                Button("撤销") {
                    guard moves.last?.after == text, let item = moves.popLast() else { return }
                    text = item.before
                    focus = item.cell
                }.disabled(moves.last?.after != text).help("撤销本次单元格移位")
            }.padding(.horizontal,12).frame(height:42).background(Color.pale)
        }
    }
    private func coordinate(_ name:String,width:CGFloat) -> some View {
        Text(name).font(.system(size:11,weight:.medium).monospacedDigit()).foregroundStyle(Color.dim)
            .frame(width:width,height:33).background(Color.deskBG)
            .overlay(Rectangle().strokeBorder(Color.line,lineWidth:0.5))
    }
    private func cell(_ row:Int,_ column:Int,width:CGFloat) -> some View {
        let key = Cell(row: row, column: column)
        let selected = focus == key
        let binding = Binding<String>(get:{ draft.value(row,column) }, set:{ value in
            var updated = GridDraft(text)
            updated.edit(value,row:row,column:column)
            text = updated.text
        })
        return TextField("",text:binding)
            .textFieldStyle(.plain).font(.system(size:13).monospacedDigit())
            .focused($focus,equals:key).accessibilityLabel(key.name)
            .padding(.horizontal,7).frame(width:width,height:33)
            .background(selected ? Color.linkInk.opacity(0.06) : row.isMultiple(of:2) ? Color.paperBG : Color.pale)
            .overlay(Rectangle().strokeBorder(selected ? Color.linkInk : Color.line,lineWidth:selected ? 1.5 : 0.5))
    }
}
