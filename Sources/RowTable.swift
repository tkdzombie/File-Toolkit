import Foundation

struct RowPick:Identifiable,Equatable {
    let id:Int
    var range:String
    var firstIsHeader=true
    var included=true
    init(_ grid:RowGrid) {
        id=grid.id
        range=grid.suggested?.ref ?? ""
        included = !grid.lines.isEmpty
    }
}

extension RowGrid {
    /// Choose a single, editable suggestion. Never infer boundaries from
    /// formatting-only cells, or assume data ended at the first empty line.
    var suggested:CellSpan? {
        guard let first=lines.first,let last=lines.last else { return nil }
        if let hint=tableHint,lines.contains(where:{ $0.number==hint.rows.lowerBound }) { return hint }
        var start=first.number
        if first.cells.count==1,lines.count>1,
           let candidate=lines.prefix(10).first(where:{ $0.cells.count>1 }) {
            start=candidate.number
        }
        var lo=16384,hi=0
        for line in lines where line.number>=start {
            for col in line.cells.keys { lo=min(lo,col);hi=max(hi,col) }
        }
        guard lo<=hi else { return nil }
        return CellSpan(rows:start...last.number,columns:lo...hi)
    }
}

struct RowOptions:Equatable {
    struct Criterion:Equatable {
        var left:String
        var right:String
    }
    enum Mode:String,CaseIterable {
        case stack="汇总",split="拆分",match="匹配",compare="核对"
        var paired:Bool { self == .match || self == .compare }
    }
    var mode=Mode.stack
    var widen=false
    var bySheet=false
    var skipTitles=true
    var deduplicate=false
    var source=false
    var key=""
    var every:Int?
    var otherKey=""
    var criteria=[Criterion]()
    var leftKeys:[String] { [key]+criteria.map(\.left) }
    var rightKeys:[String] { [otherKey.isEmpty ? key:otherKey]+criteria.map(\.right) }
    var extra:Set<String>?
    var relaxed=false
    var keepSame=false
    var compact=false
    var common=false
}

struct RowTable {
    let grid:RowGrid
    var columns=[Int]()
    var names=[String]()
    var keys=[String]()
    var lines=[RowGrid.Line]()
    var formulas=0
    var outside=0
    var repeated=0
    var partial=0
    var errors=0
    static let maxColumns=512
    static let sizeIssue=DeskError("汇总后单元格过多，请缩小范围或分批处理。")

    static func key(_ s:String) -> String {
        s.trimmingCharacters(in:.whitespacesAndNewlines)
            .folding(options:[.caseInsensitive,.widthInsensitive],locale:Locale(identifier:"en_US_POSIX"))
    }

    init(_ grid:RowGrid,pick:RowPick,skipTitles:Bool,headerOnly:Bool=false) throws {
        self.grid=grid
        let location=grid.name+" · "
        guard !grid.lines.isEmpty else { throw DeskError(location+"工作表为空，请取消勾选。") }
        let area=try CellSpan(pick.range)
        if let conflict=grid.merged.first(where:{ area.rows.overlaps($0.rows) && area.columns.overlaps($0.columns) }) {
            throw DeskError(location+conflict.ref+" 有合并单元格，请调整区域或在副本中取消合并。")
        }
        var used=IndexSet(),header=RowGrid.Line(number:0,cells:[:])
        for (i,line) in grid.lines.enumerated() {
            if i & 255 == 0 { try Task.checkCancellation() }
            if !area.rows.contains(line.number) { outside+=1;continue }
            var found=0
            let isTitle=pick.firstIsHeader && line.number==area.rows.lowerBound
            for (col,v) in line.cells where area.columns.contains(col) {
                if v.kind == .missing && (!headerOnly || isTitle) {
                    throw DeskError(location+OfficeWriter.column(col)+String(line.number)+" 缺少公式结果。请先在表格软件里重算并保存，或调整范围。")
                }
                if v.cached { formulas+=1 }
                if v.kind == .error { errors+=1 }
                if !v.empty { found+=1;used.insert(col) }
            }
            if found==0 { outside+=1;continue }
            if found<line.cells.count { partial+=1 }
            if isTitle { header=line } else { lines.append(line) }
        }
        if pick.firstIsHeader,header.cells.isEmpty {
            throw DeskError(location+"第 \(area.rows.lowerBound) 行没有可见表头，请调整区域。")
        }
        guard !used.isEmpty,used.count<=Self.maxColumns else { throw DeskError(location+"请选择 1 至 \(Self.maxColumns) 列可见数据。") }
        var seen=Set<String>()
        for col in used {
            let letter=OfficeWriter.column(col)
            let value=header.cells[col]
            let label=pick.firstIsHeader ? (value?.display ?? "").trimmingCharacters(in:.whitespacesAndNewlines):letter
            guard !label.isEmpty,label.utf16.count<=255,value?.kind != .error else {
                throw DeskError(location+letter+" 列表头为空、过长或有错。请调整范围或关闭首行作表头。")
            }
            let key=Self.key(label)
            guard seen.insert(key).inserted else { throw DeskError(location+"有重名列“\(label)”，请修改表头或调整区域。") }
            columns.append(col)
            names.append(label)
            keys.append(key)
        }
        if !headerOnly,skipTitles,pick.firstIsHeader,names.count>1 {
            let before=lines.count
            lines.removeAll { line in
                for (j,col) in columns.enumerated() {
                    guard let value=line.cells[col],value.kind == .text,value.raw.utf16.count<=255,
                          Self.key(value.raw)==keys[j] else { return false }
                }
                return true
            }
            repeated=before-lines.count
        }
    }

    func index(_ name:String) throws -> Int {
        guard let i=keys.firstIndex(of:Self.key(name)) else { throw DeskError("请在“\(grid.name)”中选择对应的列。") }
        return i
    }
    func values(_ line:RowGrid.Line) -> [RowValue] { columns.map { line.cells[$0] ?? .blank } }
}
