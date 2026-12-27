import Foundation

struct RowReport {
    struct Sheet {
        enum Mark:String { case added="新增",removed="删除",changed="变化",same="相同",found="已匹配",absent="未匹配" }
        var name:String
        var headers:[String]
        var rows=[[RowValue]]()
        var marked=[Int:Mark]()
        var changes=[Int:IndexSet]()
    }
    let id=UUID()
    var sheets=[Sheet]()
    var formulas=0,errors=0,hiddenRows=0,hiddenColumns=0,hiddenSheets=0,hiddenCells=0
    var outside=0,partial=0,repeated=0,duplicates=0
    var added=0,removed=0,changed=0,same=0,matched=0,unmatched=0,unused=0
    var omitted=[String]()
    var count:Int { sheets.reduce(0) { $0+$1.rows.count } }
    var skipped:Bool { hiddenRows+hiddenColumns+hiddenSheets+hiddenCells+outside+partial+repeated+duplicates>0 }
    private static let sheetLimit=200
    static let tooMany=DeskError("分组超过 200 份，请改用较少的分类或增加每份行数。")

    static func make(_ book:RowBook,_ picks:[RowPick],_ options:RowOptions) throws -> Self {
        try Task.checkCancellation()
        guard !picks.isEmpty,Set(picks.map(\.id)).count==picks.count else { throw DeskError("请勾选要处理的工作表。") }
        if options.mode.paired,picks.count != 2 { throw DeskError("请只勾选两张表。") }
        var result=Self()
        result.hiddenSheets=book.hiddenSheets
        let inputs=try picks.map { pick -> RowTable in
            guard book.grids.indices.contains(pick.id),book.grids[pick.id].id==pick.id else {
                throw DeskError("工作表已变更，请重新导入。")
            }
            let grid=book.grids[pick.id]
            let table=try RowTable(grid,pick:pick,skipTitles:options.skipTitles)
            result.formulas+=table.formulas
            result.errors+=table.errors
            result.hiddenRows+=grid.hiddenRows
            result.hiddenColumns+=grid.hiddenColumns
            result.hiddenCells+=grid.hiddenCells
            result.outside+=table.outside
            result.partial+=table.partial
            result.repeated+=table.repeated
            return table
        }
        if options.mode.paired {
            try result.pair(inputs[0],inputs[1],options)
        } else {
            var groups=[[RowTable]](),indices=[String:Int]()
            for table in inputs {
                let key=options.mode == .stack && options.bySheet ? RowTable.key(table.grid.name):""
                let i=indices[key] ?? groups.count
                if i==groups.count { groups.append([]);indices[key]=i }
                groups[i].append(table)
            }
            guard groups.count<=sheetLimit else { throw tooMany }
            var cells=0
            for group in groups {
                let title=options.mode == .stack && options.bySheet ? group[0].grid.name:"汇总"
                let sheet=try result.stack(group,options,title:title,cells:&cells)
                if options.mode == .split { try result.split(sheet,options) }
                else { result.sheets.append(sheet) }
            }
        }
        var names=Set<String>()
        for i in result.sheets.indices {
            let name=result.sheets[i].name
            result.sheets[i].name=Self.tabName(name,existing:&names)
        }
        try Task.checkCancellation()
        return result
    }

    static func unique(_ label:String,taken:inout Set<String>) -> String {
        var suffix=1,value=label
        while !taken.insert(RowTable.key(value)).inserted {
            suffix+=1
            value=label+" "+String(suffix)
        }
        return value
    }

    private mutating func stack(_ inputs:[RowTable],_ options:RowOptions,title:String,cells:inout Int) throws -> Sheet {
        var titles=[String](),positions=[String:Int]()
        for (n,t) in inputs.enumerated() {
            if n>0,!options.widen {
                let missing=inputs[0].keys.enumerated().first { !t.keys.contains($0.element) }
                if let missing {
                    throw DeskError("“\(t.grid.source)”缺少“\(inputs[0].names[missing.offset])”列。可开启「缺列补空」。")
                }
                if let extra=t.keys.firstIndex(where:{ positions[$0]==nil }) {
                    throw DeskError("“\(t.grid.source)”多出“\(t.names[extra])”列。可开启「缺列补空」。")
                }
            }
            for (i,key) in t.keys.enumerated() where positions[key]==nil {
                positions[key]=titles.count
                titles.append(t.names[i])
            }
            guard titles.count<=RowTable.maxColumns else { throw DeskError("合并后列数超过 \(RowTable.maxColumns)，请分批处理。") }
        }
        let width=titles.count
        if options.source {
            var taken=Set(positions.keys)
            for label in ["来源文件","工作表","原行号"] { titles.append(Self.unique(label,taken:&taken)) }
        }
        var output=Sheet(name:title,headers:titles),seen=Set<[RowValue]>()
        for table in inputs {
            let map=try table.keys.map { key -> Int in
                guard let i=positions[key] else { throw DeskError("工作表列名已变化。") }
                return i
            }
            for (n,line) in table.lines.enumerated() {
                if n & 255==0 { try Task.checkCancellation() }
                cells+=titles.count
                guard cells<=2_000_000 else { throw RowTable.sizeIssue }
                var row=[RowValue](repeating:.blank,count:width)
                for (i,col) in table.columns.enumerated() {
                    guard var v=line.cells[col] else { continue }
                    v.cached=false
                    row[map[i]]=v
                }
                if options.deduplicate,!seen.insert(row).inserted { duplicates+=1;continue }
                if options.source {
                    row.append(.text(table.grid.file.lastPathComponent))
                    row.append(.text(table.grid.name))
                    row.append(RowValue(kind:.number,raw:String(line.number)))
                }
                output.rows.append(row)
            }
        }
        guard !output.rows.isEmpty else { throw DeskError("“\(title)”没有明细行，请检查区域和表头。") }
        return output
    }

    private mutating func split(_ sheet:Sheet,_ options:RowOptions) throws {
        if let size=options.every {
            guard (1...1048575).contains(size) else { throw DeskError("请填写 1 至 1,048,575 之间的行数。") }
            guard (sheet.rows.count-1)/size<Self.sheetLimit else { throw Self.tooMany }
            for i in stride(from:0,to:sheet.rows.count,by:size) {
                try Task.checkCancellation()
                guard sheets.count<Self.sheetLimit else { throw Self.tooMany }
                let name=String(format:"明细 %03ld",sheets.count+1)
                sheets.append(Sheet(name:name,headers:sheet.headers,rows:Array(sheet.rows[i..<min(i+size,sheet.rows.count)])))
            }
        } else {
            let key=RowTable.key(options.key)
            guard let i=sheet.headers.firstIndex(where:{ RowTable.key($0)==key }) else { throw DeskError("请选择拆分依据。") }
            var groups=[Token:Int]()
            for (n,row) in sheet.rows.enumerated() {
                if n & 255==0 { try Task.checkCancellation() }
                let value=row[i],key=Self.token(value,relaxed:options.relaxed)
                guard value.kind != .error else { throw DeskError("拆分列有错误值，请检查第 \(n+1) 条数据。") }
                let slot=groups[key] ?? sheets.count
                if slot==sheets.count {
                    guard sheets.count<Self.sheetLimit else { throw Self.tooMany }
                    groups[key]=slot
                    let name=value.empty ? "空白":value.display
                    sheets.append(Sheet(name:name,headers:sheet.headers))
                }
                sheets[slot].rows.append(row)
            }
        }
    }

    static func tabName(_ value:String,existing:inout Set<String>) -> String {
        let unsafe=CharacterSet(charactersIn:"[]:/\\?*").union(.controlCharacters)
        let trim=CharacterSet(charactersIn:"'").union(.whitespacesAndNewlines)
        let cleaned=value.components(separatedBy:unsafe).filter { !$0.isEmpty }.joined(separator:" ").trimmingCharacters(in:trim)
        let safe=cleaned.contains("_x") ? cleaned.replacingOccurrences(of:"_(?=x[0-9a-fA-F]{4}_)",with:"＿",options:.regularExpression):cleaned
        let name=safe.isEmpty || safe.lowercased()=="history" ? "分组":safe
        for i in 1...existing.count+2 {
            let suffix=i==1 ? "":" (\(i))"
            var stem=""
            for c in name {
                guard stem.utf16.count+c.utf16.count+suffix.utf16.count<=31 else { break }
                stem.append(c)
            }
            stem=stem.trimmingCharacters(in:trim)
            let candidate=(stem.isEmpty ? "分组":stem)+suffix
            if candidate.lowercased() != "history",existing.insert(RowTable.key(candidate)).inserted { return candidate }
        }
        return String(UUID().uuidString.prefix(25))
    }

    enum Token:Hashable { case blank,content(String) }
    static func token(_ value:RowValue,relaxed:Bool) -> Token {
        guard !value.empty else { return .blank }
        let key:String
        if value.kind == .number,!value.format.padded {
            if value.format.calendarDate {
                let full=RowFormat(id:22).show(value.raw)
                key=full.hasSuffix(" 00:00") ? String(full.dropLast(6)):full
            } else {
                key=decimal(value.raw)
            }
        } else { key=value.display }
        let content=relaxed ? RowTable.key(key):key
        return content.isEmpty ? .blank:.content(content)
    }

    /// Keep the source decimal digits. Double comparisons can conflate
    /// distinct account numbers that are longer than 15 significant digits.
    static func decimal(_ raw:String) -> String {
        if !raw.utf8.contains(where:{ $0==46 || $0==69 || $0==101 || $0==43 }),
           !raw.hasPrefix("0"),!raw.hasPrefix("-0") { return raw }
        let parts=raw.lowercased().split(separator:"e",omittingEmptySubsequences:false)
        let exponent=parts.count==2 ? Int(parts[1]):0
        guard let exponent,(-320...320).contains(exponent),let base=parts.first else { return raw }
        let pieces=base.drop(while:{ $0=="-" || $0=="+" }).split(separator:".",omittingEmptySubsequences:false)
        var digits=pieces.joined()
        if digits.allSatisfy({ $0=="0" }) { return "0" }
        var offset=(pieces.first?.count ?? 0)+exponent
        while digits.first=="0" { digits.removeFirst();offset-=1 }
        while digits.last=="0" { digits.removeLast() }
        let sign=raw.hasPrefix("-") ? "-":""
        if offset<=0 { return sign+"0."+String(repeating:"0",count:-offset)+digits }
        if offset>=digits.count { return sign+digits+String(repeating:"0",count:offset-digits.count) }
        return sign+digits.prefix(offset)+"."+digits.dropFirst(offset)
    }
}
