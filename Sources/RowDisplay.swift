import Foundation

extension RowGrid {
    var usedColumns:[Int] {
        var cols=IndexSet()
        for line in lines {
            for i in line.cells.keys { cols.insert(i) }
        }
        return Array(cols)
    }
}

/// Indices in the onscreen table are dense. Worksheet positions stay
/// sparse across gaps and hidden rows or columns.
struct RowDisplay {
    struct Cell:Equatable {
        let row:Int
        let column:Int
        init(_ row:Int,_ column:Int) { self.row=row;self.column=column }
    }
    enum Contents {
        case source(RowGrid,[Int],RowPick)
        case result(RowReport.Sheet)
    }
    let id:UUID
    let position:Int
    let contents:Contents
    var key:String { id.uuidString+"/"+String(position) }
    var isSource:Bool { if case .source=contents { return true };return false }
    var rowCount:Int {
        switch contents {
        case .source(let g,_,_):return g.lines.count
        case .result(let sheet):return sheet.rows.count
        }
    }
    var columnCount:Int {
        switch contents {
        case .source(_,let cols,_):return cols.count
        case .result(let sheet):return sheet.headers.count
        }
    }
    var span:CellSpan? {
        guard case .source(_,_,let pick)=contents else { return nil }
        return try? CellSpan(pick.range)
    }
    var firstIsHeader:Bool {
        guard case .source(_,_,let pick)=contents else { return true }
        return pick.firstIsHeader
    }
    var headers:[String] {
        switch contents {
        case .source(_,let cols,_):return cols.map(OfficeWriter.column)
        case .result(let sheet):return sheet.headers
        }
    }
    func rowNumber(_ row:Int) -> Int {
        guard case .source(let grid,_,_)=contents,grid.lines.indices.contains(row) else { return row+2 }
        return grid.lines[row].number
    }
    func columnNumber(_ index:Int) -> Int {
        guard case .source(_,let cols,_)=contents,cols.indices.contains(index) else { return index }
        return cols[index]
    }
    func contains(_ cell:Cell) -> Bool {
        cell.row>=0 && cell.row<rowCount && cell.column>=0 && cell.column<columnCount
    }
    func value(_ cell:Cell) -> RowValue {
        guard contains(cell) else { return .blank }
        switch contents {
        case .source(let g,let cols,_):return g.lines[cell.row].cells[cols[cell.column]] ?? .blank
        case .result(let sheet):
            let row=sheet.rows[cell.row]
            return row.indices.contains(cell.column) ? row[cell.column]:.blank
        }
    }
    func drag(from a:Cell,to b:Cell) -> CellSpan? {
        guard isSource,contains(a),contains(b) else { return nil }
        let rows=rowNumber(min(a.row,b.row))...rowNumber(max(a.row,b.row))
        let cols=columnNumber(min(a.column,b.column))...columnNumber(max(a.column,b.column))
        return CellSpan(rows:rows,columns:cols)
    }
    func headerFrom(_ row:Int) -> CellSpan? {
        guard case .source(let g,let columns,_)=contents,g.lines.indices.contains(row),let last=g.lines.last,
              let firstCol=columns.first,let lastCol=columns.last else { return nil }
        let n=g.lines[row].number
        let end=span?.rows.upperBound ?? last.number
        let cols=span?.columns ?? firstCol...lastCol
        return CellSpan(rows:n...(n>=end ? last.number:end),columns:cols)
    }
    func search(_ text:String) throws -> [Cell] {
        let needle=text.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !needle.isEmpty else { return [] }
        var hits=[Cell]()
        func match(_ v:RowValue) -> Bool {
            !v.empty && v.display.range(of:needle,options:[.caseInsensitive,.widthInsensitive]) != nil
        }
        switch contents {
        case .source(let grid,let cols,_):
            let position=Dictionary(uniqueKeysWithValues:cols.enumerated().map { ($0.element,$0.offset) })
            for (r,line) in grid.lines.enumerated() {
                if r & 255==0 { try Task.checkCancellation() }
                for c in line.cells.keys.sorted() {
                    if let value=line.cells[c],match(value),let slot=position[c] {
                        hits.append(Cell(r,slot))
                        if hits.count>=10_000 { return hits }
                    }
                }
            }
        case .result(let sheet):
            for (r,row) in sheet.rows.enumerated() {
                if r & 255==0 { try Task.checkCancellation() }
                for (c,value) in row.enumerated() where match(value) {
                    hits.append(Cell(r,c))
                    if hits.count>=10_000 { return hits }
                }
            }
        }
        return hits
    }
}
