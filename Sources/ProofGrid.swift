import SwiftUI

/// Ragged TSV stays ragged. Do not create padding unless the user actually
/// enters a value beyond the last populated column of a short row.
struct GridDraft {
    private(set) var rows:[[String]]
    init(_ text:String) { rows = TextEngine.correctedRows(text) }
    var text:String { rows.map { $0.joined(separator:"\t") }.joined(separator:"\n") }
    var width:Int { rows.map(\.count).max() ?? 0 }
    var editable:Bool { (2...50).contains(width) && rows.count <= 4000 }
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
    @FocusState private var focus:String?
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
    }
    private func coordinate(_ name:String,width:CGFloat) -> some View {
        Text(name).font(.system(size:11,weight:.medium).monospacedDigit()).foregroundStyle(Color.dim)
            .frame(width:width,height:33).background(Color.deskBG)
            .overlay(Rectangle().strokeBorder(Color.line,lineWidth:0.5))
    }
    private func cell(_ row:Int,_ column:Int,width:CGFloat) -> some View {
        let name = OfficeWriter.column(column) + String(row+1)
        let selected = focus == name
        let binding = Binding<String>(get:{ draft.value(row,column) }, set:{ value in
            var updated = GridDraft(text)
            updated.edit(value,row:row,column:column)
            text = updated.text
        })
        return TextField("",text:binding)
            .textFieldStyle(.plain).font(.system(size:13).monospacedDigit())
            .focused($focus,equals:name).accessibilityLabel(name)
            .padding(.horizontal,7).frame(width:width,height:33)
            .background(selected ? Color.linkInk.opacity(0.06) : row.isMultiple(of:2) ? Color.paperBG : Color.pale)
            .overlay(Rectangle().strokeBorder(selected ? Color.linkInk : Color.line,lineWidth:selected ? 1.5 : 0.5))
    }
}
