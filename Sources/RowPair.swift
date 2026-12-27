import Foundation

extension RowReport {
    /// A match leaves all rows of the first table intact. A comparison
    /// requires a unique non-empty identifier on both sides.
    mutating func pair(_ left:RowTable,_ right:RowTable,_ options:RowOptions) throws {
        let a=try left.index(options.key),b=try right.index(options.otherKey.isEmpty ? options.key:options.otherKey)
        let compare=options.mode == .compare
        func key(_ table:RowTable,_ line:RowGrid.Line,_ i:Int,required:Bool) throws -> Token {
            let value=line.cells[table.columns[i]] ?? .blank
            let k=Self.token(value,relaxed:options.relaxed)
            guard value.kind != .error,!(required && k == .blank) else {
                throw DeskError("“\(table.grid.source)”第 \(line.number) 行的“\(table.names[i])”为空或有错。")
            }
            return k
        }
        func duplicate(_ table:RowTable,_ i:Int,_ line:RowGrid.Line,_ previous:Int) -> DeskError {
            DeskError("“\(table.grid.source)”的“\(table.names[i])”第 \(previous)、\(line.number) 行重复，请改用唯一列。")
        }
        var index=[Token:Int]()
        for (n,line) in right.lines.enumerated() {
            if n & 255==0 { try Task.checkCancellation() }
            let k=try key(right,line,b,required:true)
            if let previous=index.updateValue(n,forKey:k) { throw duplicate(right,b,line,right.lines[previous].number) }
        }
        var paired=[Int?](),used=Set<Int>(),seen=[Token:Int]()
        for (i,line) in left.lines.enumerated() {
            if i & 255==0 { try Task.checkCancellation() }
            let k=try key(left,line,a,required:compare)
            if compare,let prev=seen.updateValue(line.number,forKey:k) { throw duplicate(left,a,line,prev) }
            if let n=index[k] { used.insert(n);paired.append(n);matched+=1 }
            else { paired.append(nil) }
        }
        unmatched=left.lines.count-matched
        unused=right.lines.count-used.count
        if compare {
            try diff(left,right,a:a,b:b,links:paired,used:used,all:options.keepSame)
        } else {
            try join(left,right,b:b,links:paired,extra:options.extra)
        }
    }

    private mutating func join(_ left:RowTable,_ right:RowTable,b:Int,links:[Int?],extra:Set<String>?) throws {
        guard !left.lines.isEmpty,!right.lines.isEmpty else { throw DeskError("请分别选择包含数据的主表和对照表。") }
        let selected=right.names.indices.filter { $0 != b && (extra?.contains(right.names[$0]) ?? true) }
        guard !selected.isEmpty,extra==nil || selected.count==extra?.count else { throw DeskError("请选择要取回的列。") }
        var taken=Set(left.keys),names=left.names
        for j in selected {
            let title=right.names[j]+(taken.contains(right.keys[j]) ? " · 对照":"")
            names.append(Self.unique(title,taken:&taken))
        }
        names.append(Self.unique("匹配状态",taken:&taken))
        guard names.count*links.count<=2_000_000 else { throw RowTable.sizeIssue }
        var sheet=Sheet(name:"匹配",headers:names),bytes=0
        for (i,line) in left.lines.enumerated() {
            if i & 255==0 { try Task.checkCancellation() }
            var row=left.values(line)
            let record=links[i].map { right.lines[$0] }
            for j in selected {
                let v=record?.cells[right.columns[j]] ?? .blank
                bytes+=v.raw.utf8.count
                guard bytes<=96*1024*1024 else { throw RowTable.sizeIssue }
                row.append(v)
            }
            let mark:Sheet.Mark=record==nil ? .absent:.found
            row.append(.text(mark.rawValue))
            sheet.marked[i]=mark
            sheet.rows.append(row)
        }
        sheets.append(sheet)
    }

    static func equal(_ a:RowValue,_ b:RowValue) -> Bool {
        if a.empty,b.empty { return true }
        if a.kind == .number && b.kind == .number {
            guard a.format.calendarDate==b.format.calendarDate else { return false }
            if a.format.padded || b.format.padded { return a.display==b.display }
            return decimal(a.raw)==decimal(b.raw)
        }
        if a.kind==b.kind { return a.raw==b.raw }
        if a.kind == .text || b.kind == .text { return token(a,relaxed:false)==token(b,relaxed:false) }
        return false
    }

    private mutating func diff(_ left:RowTable,_ right:RowTable,a:Int,b:Int,
                               links:[Int?],used:Set<Int>,all:Bool) throws {
        let ai=left.keys.indices.filter { $0 != a }
        let map=Dictionary(uniqueKeysWithValues:right.keys.enumerated().filter { $0.offset != b }.map { ($0.element,$0.offset) })
        let bi=ai.compactMap { map[left.keys[$0]] }
        guard !ai.isEmpty,ai.count==bi.count,ai.count==map.count else {
            throw DeskError("除编号列外，请选取列名一致的两块数据。")
        }
        var taken=Set<String>()
        var names=["状态",left.names[a],"差异列"].map { Self.unique($0,taken:&taken) }
        for i in ai {
            names.append(Self.unique("原 · "+left.names[i],taken:&taken))
            names.append(Self.unique("新 · "+left.names[i],taken:&taken))
        }
        guard names.count*(left.lines.count+unused)<=2_000_000 else { throw RowTable.sizeIssue }
        var sheet=Sheet(name:"核对",headers:names)
        func inspect(_ old:RowGrid.Line?,_ new:RowGrid.Line?) throws {
            var row=[RowValue.blank,old?.cells[left.columns[a]] ?? new?.cells[right.columns[b]] ?? .blank,.blank]
            var delta=IndexSet(),changedLabels=[String]()
            for (i,j) in zip(ai,bi) {
                let lhs=old?.cells[left.columns[i]] ?? .blank,rhs=new?.cells[right.columns[j]] ?? .blank
                if old != nil,new != nil,!Self.equal(lhs,rhs) {
                    delta.insert(integersIn:row.count..<row.count+2)
                    changedLabels.append(left.names[i])
                }
                row.append(lhs)
                row.append(rhs)
            }
            let mark:Sheet.Mark
            if old==nil { added+=1;mark = .added }
            else if new==nil { removed+=1;mark = .removed }
            else if delta.isEmpty { same+=1;mark = .same;if !all { return } }
            else {
                changed+=1
                mark = .changed
                let label=changedLabels.joined(separator:"、")
                row[2] = .text(label.utf16.count<=32767 ? label:"\(changedLabels.count) 列")
                sheet.changes[sheet.rows.count]=delta
            }
            row[0] = .text(mark.rawValue)
            sheet.marked[sheet.rows.count]=mark
            sheet.rows.append(row)
        }
        for (i,line) in left.lines.enumerated() {
            if i & 255==0 { try Task.checkCancellation() }
            try inspect(line,links[i].map { right.lines[$0] })
        }
        for (i,line) in right.lines.enumerated() where !used.contains(i) {
            if i & 255==0 { try Task.checkCancellation() }
            try inspect(nil,line)
        }
        sheets.append(sheet)
    }
}
