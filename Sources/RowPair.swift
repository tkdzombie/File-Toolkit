import Foundation

extension RowReport {
    /// A match leaves all rows of the first table intact. A comparison
    /// requires a unique non-empty identifier on both sides.
    mutating func pair(_ left:RowTable,_ right:RowTable,_ options:RowOptions) throws {
        let a=try options.leftKeys.map(left.index)
        let b=try options.rightKeys.map(right.index)
        guard a.count<=8,Set(a).count==a.count,Set(b).count==b.count else {
            throw DeskError("请用 1 至 8 个不同的列匹配。")
        }
        let compare=options.mode == .compare
        func key(_ table:RowTable,_ line:RowGrid.Line,_ fields:[Int],required:Bool) throws -> [Token] {
            try fields.map { i in
                let value=line.cells[table.columns[i]] ?? .blank
                let k=Self.token(value,relaxed:options.relaxed)
                guard value.kind != .error,!(required && k == .blank) else {
                    throw DeskError("“\(table.grid.source)”第 \(line.number) 行的“\(table.names[i])”为空或有错。")
                }
                return k
            }
        }
        func duplicate(_ table:RowTable,_ fields:[Int],_ line:RowGrid.Line,_ previous:Int) -> DeskError {
            let labels=fields.map { table.names[$0] }.joined(separator:" + ")
            return DeskError("“\(table.grid.source)”的“\(labels)”第 \(previous)、\(line.number) 行重复，请改用唯一列或添加匹配列。")
        }
        var index=[[Token]:Int]()
        for (n,line) in right.lines.enumerated() {
            if n & 255==0 { try Task.checkCancellation() }
            let k=try key(right,line,b,required:true)
            if let previous=index.updateValue(n,forKey:k) { throw duplicate(right,b,line,right.lines[previous].number) }
        }
        var paired=[Int?](),used=Set<Int>(),seen=[[Token]:Int]()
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
            try diff(left,right,a:a,b:b,links:paired,used:used,options:options)
        } else {
            try join(left,right,b:b,links:paired,extra:options.extra)
        }
    }

    private mutating func join(_ left:RowTable,_ right:RowTable,b:[Int],links:[Int?],extra:Set<String>?) throws {
        guard !left.lines.isEmpty,!right.lines.isEmpty else { throw DeskError("请分别选择包含数据的主表和对照表。") }
        let selected=right.names.indices.filter { !b.contains($0) && (extra?.contains(right.names[$0]) ?? true) }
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

    private mutating func diff(_ left:RowTable,_ right:RowTable,a:[Int],b:[Int],
                               links:[Int?],used:Set<Int>,options:RowOptions) throws {
        let original=left.keys.indices.filter { !a.contains($0) }
        let map=Dictionary(uniqueKeysWithValues:right.keys.enumerated().filter { !b.contains($0.offset) }.map { ($0.element,$0.offset) })
        let ai=original.filter { map[left.keys[$0]] != nil }
        let bi=ai.compactMap { map[left.keys[$0]] }
        guard !ai.isEmpty else { throw DeskError("除编号列外，两表没有同名列。请检查区域和表头。") }
        if ai.count != original.count || ai.count != map.count {
            guard options.common else {
                throw DeskError("两表列名不同。请调整区域，或勾选「仅核对同名列」。")
            }
            let usedNames=Set(ai.map { left.keys[$0] })
            omitted=original.filter { !usedNames.contains(left.keys[$0]) }.map { left.names[$0] }
            omitted+=right.names.indices.filter { !b.contains($0) && !usedNames.contains(right.keys[$0]) }.map { right.names[$0] }
        }
        var taken=Set<String>()
        let compact=options.compact
        let captions=["状态"]+a.map { left.names[$0] }+(compact ? ["字段","原值","新值"]:["差异列"])
        let firstValue=2+a.count
        var names=captions.map { Self.unique($0,taken:&taken) }
        for i in ai where !compact {
            names.append(Self.unique("原 · "+left.names[i],taken:&taken))
            names.append(Self.unique("新 · "+left.names[i],taken:&taken))
        }
        guard names.count*(left.lines.count+unused)<=2_000_000 else { throw RowTable.sizeIssue }
        var sheet=Sheet(name:compact ? "差异明细":"核对",headers:names)
        var bytes=0
        func inspect(_ old:RowGrid.Line?,_ new:RowGrid.Line?) throws {
            let ids:[RowValue]=zip(a,b).map { i,j in
                old?.cells[left.columns[i]] ?? new?.cells[right.columns[j]] ?? .blank
            }
            var row=[RowValue.blank]+ids+[.blank]
            var delta=IndexSet(),changedLabels=[String]()
            var pairs=[(String,RowValue,RowValue)]()
            for (i,j) in zip(ai,bi) {
                let lhs=old?.cells[left.columns[i]] ?? .blank,rhs=new?.cells[right.columns[j]] ?? .blank
                if !Self.equal(lhs,rhs) {
                    if compact { pairs.append((left.names[i],lhs,rhs)) }
                    else {
                        delta.insert(integersIn:row.count..<row.count+2)
                        changedLabels.append(left.names[i])
                    }
                }
                if !compact { row.append(lhs);row.append(rhs) }
            }
            let mark:Sheet.Mark
            if old==nil { added+=1;mark = .added }
            else if new==nil { removed+=1;mark = .removed }
            else if delta.isEmpty && pairs.isEmpty { same+=1;mark = .same;if !options.keepSame { return } }
            else { changed+=1;mark = .changed }
            if compact {
                if pairs.isEmpty { pairs.append(("",.blank,.blank)) }
                let keyBytes=ids.reduce(0) { $0+$1.raw.utf8.count }
                for (title,lhs,rhs) in pairs {
                    bytes+=keyBytes+title.utf8.count+lhs.raw.utf8.count+rhs.raw.utf8.count
                    guard bytes<=96*1024*1024,sheet.rows.count<249_999,
                          (sheet.rows.count+1)*names.count<=2_000_000 else { throw RowTable.sizeIssue }
                    sheet.marked[sheet.rows.count]=mark
                    if mark == .changed { sheet.changes[sheet.rows.count]=IndexSet([firstValue,firstValue+1]) }
                    sheet.rows.append([.text(mark.rawValue)]+ids+[.text(title),lhs,rhs])
                }
            } else {
                if mark == .changed {
                    let label=changedLabels.joined(separator:"、")
                    row[firstValue-1] = .text(label.utf16.count<=32767 ? label:"\(changedLabels.count) 列")
                    sheet.changes[sheet.rows.count]=delta
                }
                row[0] = .text(mark.rawValue)
                sheet.marked[sheet.rows.count]=mark
                sheet.rows.append(row)
            }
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
