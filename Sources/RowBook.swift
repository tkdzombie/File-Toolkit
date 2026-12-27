import Foundation

struct CellSpan:Equatable {
    let rows:ClosedRange<Int>
    let columns:ClosedRange<Int>
    init(rows:ClosedRange<Int>,columns:ClosedRange<Int>) {
        self.rows=rows
        self.columns=columns
    }
    static func address(_ text:String) throws -> (col:Int,row:Int) {
        let bad=DeskError("请使用有效的 Excel 单元格地址。")
        guard !text.isEmpty,text.utf8.count<=12 else { throw bad }
        var x=0,y=0
        for byte in text.utf8 {
            if (65...90).contains(byte) || (97...122).contains(byte) {
                guard y==0 else { throw bad }
                x=x*26+Int(byte & 31)
                guard x<=16384 else { throw bad }
            } else if (48...57).contains(byte) {
                guard x>0,y>0 || byte != 48 else { throw bad }
                y=y*10+Int(byte)-48
                guard y<=1048576 else { throw bad }
            } else { throw bad }
        }
        guard x>0,y>0 else { throw bad }
        return (x-1,y)
    }
    init(_ range:String) throws {
        let values=range.replacingOccurrences(of:"$",with:"").replacingOccurrences(of:"：",with:":")
            .split(separator:":",omittingEmptySubsequences:false)
        guard (1...2).contains(values.count) else { throw DeskError("请填写一个区域，如 A2:F80。") }
        let a=try Self.address(String(values[0]).trimmingCharacters(in:.whitespacesAndNewlines))
        let b=try Self.address(String(values.last!).trimmingCharacters(in:.whitespacesAndNewlines))
        guard a.col<=b.col,a.row<=b.row else { throw DeskError("请先填写左上角，再填右下角。") }
        self.init(rows:a.row...b.row,columns:a.col...b.col)
    }
    var ref:String {
        OfficeWriter.column(columns.lowerBound)+String(rows.lowerBound)+":" +
            OfficeWriter.column(columns.upperBound)+String(rows.upperBound)
    }
}

struct RowGrid:Identifiable {
    struct Line {
        let number:Int
        var cells:[Int:RowValue]
    }
    let id:Int
    let file:URL
    let name:String
    var lines=[Line]()
    var hiddenRows=0
    var hiddenColumns=0
    var hiddenCells=0
    var merged=[CellSpan]()
    var tableHint:CellSpan?
    var source:String { file.pathExtension.lowercased()=="xlsx" ? file.lastPathComponent+" · "+name:file.lastPathComponent }
}

struct RowBook {
    static let types=["xlsx","csv","tsv"]
    let grids:[RowGrid]
    let hiddenSheets:Int
    final class Budget {
        private var cells=0,bytes=0,lines=0
        func reserve(_ value:RowValue?) throws {
            if let value { cells+=1; bytes+=value.raw.utf8.count }
            else { lines+=1 }
            guard cells<=1_000_000,lines<=250_000,bytes<=96*1024*1024 else {
                throw DeskError("数据较多，请每次导入不超过 25 万行、100 万个单元格。")
            }
        }
    }

    static func read(_ files:[URL]) throws -> Self {
        guard (1...200).contains(files.count) else { throw DeskError("请选择 1 到 200 份表格。") }
        var grids=[RowGrid](),hidden=0
        let budget=Budget()
        for file in files {
            try Task.checkCancellation()
            do {
                try autoreleasepool {
                    switch file.pathExtension.lowercased() {
                    case "xlsx":
                        let book=try BookParts(file)
                        hidden+=book.tabs.count-book.visible.count
                        guard grids.count+book.visible.count<=500 else { throw DeskError("可见工作表超过 500 张。") }
                        let values=try RowCells(book)
                        for i in book.visible {
                            let tab=book.tabs[i]
                            var grid=RowGrid(id:grids.count,file:file,name:tab.name)
                            let tables=book.tables.filter { $0.sheet==i }
                            if tables.count==1,let xml=tables.first?.xml,let ref=xml["ref"],xml["headerRowCount"] != "0" {
                                let span=try CellSpan(ref)
                                let totals=Int(xml["totalsRowCount"] ?? "0") ?? 0
                                if totals>=0,totals<span.rows.count {
                                    grid.tableHint=CellSpan(rows:span.rows.lowerBound...(span.rows.upperBound-totals),columns:span.columns)
                                }
                            }
                            let reader=RowSheet(grid,values:values,budget:budget)
                            grids.append(try autoreleasepool { try reader.read(tab.path) })
                        }
                    case "csv","tsv":
                        guard grids.count<500 else { throw DeskError("可见工作表超过 500 张。") }
                        var grid=RowGrid(id:grids.count,file:file,name:file.deletingPathExtension().lastPathComponent)
                        let rows=try TextInput.table(file)
                        for (index,fields) in rows.enumerated() {
                            if index & 255==0 { try Task.checkCancellation() }
                            var line=RowGrid.Line(number:index+1,cells:[:])
                            for (j,raw) in fields.enumerated() where !raw.isEmpty {
                                let cell=RowValue.text(try RowValue.checked(raw))
                                try budget.reserve(cell)
                                line.cells[j]=cell
                            }
                            if !line.cells.isEmpty { try budget.reserve(nil);grid.lines.append(line) }
                        }
                        grids.append(grid)
                    default: throw DeskError("请选择 XLSX、CSV 或 TSV 文件。")
                    }
                }
            } catch let e as DeskError { throw DeskError(file.lastPathComponent+" · "+e.localizedDescription) }
        }
        return RowBook(grids:grids,hiddenSheets:hidden)
    }
}

/// Shared rich text and display formats are resolved once per workbook.
final class RowCells {
    let book:BookParts
    private var strings=[Int:String]()
    private var styles=[RowFormat]()

    init(_ book:BookParts) throws {
        self.book=book
        var formats=[Int:String]()
        for item in book.styles?.first("numFmts")?.elements("numFmt") ?? [] {
            guard let id=item["numFmtId"].flatMap(Int.init),(0...65535).contains(id),
                  let code=item["formatCode"],code.utf16.count<=512,formats[id]==nil else {
                throw DeskError("数字格式损坏或重复。")
            }
            formats[id]=code
        }
        for item in book.styles?.first("cellXfs")?.elements("xf") ?? [] {
            guard let id=Int(item["numFmtId"] ?? "0"),(0...65535).contains(id),styles.count<65536 else {
                throw DeskError("单元格样式无效。")
            }
            styles.append(RowFormat(id:id,code:formats[id]))
        }
        if styles.isEmpty { styles=[RowFormat()] }
    }

    func masked(_ style:Int) throws -> Bool {
        guard styles.indices.contains(style) else { throw DeskError("单元格样式损坏。") }
        return styles[style].custom==";;;"
    }
    func cell(type:String,style:Int,value:String?,formula:Bool) throws -> RowValue {
        let bad=DeskError("单元格值或格式损坏。")
        guard styles.indices.contains(style) else { throw bad }
        if formula && (value==nil || (value=="" && type != "str" && type != "inlineStr")) {
            return RowValue(kind:.missing,raw:"",cached:true)
        }
        guard let v=value else { return .blank }
        switch type {
        case "s":
            guard let i=Int(v),book.text.indices.contains(i) else { throw bad }
            if let s=strings[i] { return RowValue(kind:.text,raw:s,cached:formula) }
            var text=""
            for child in book.text[i].children {
                if child.name=="t" { text+=child.text }
                else if child.name=="r" { for t in child.elements("t") { text+=t.text } }
            }
            let s=try RowValue.decoded(text)
            strings[i]=s
            return RowValue(kind:.text,raw:s,cached:formula)
        case "str","inlineStr": return RowValue(kind:.text,raw:try RowValue.decoded(v),cached:formula)
        case "b":
            guard ["1","0","true","false"].contains(v) else { throw bad }
            return RowValue(kind:.boolean,raw:v=="1" || v=="true" ? "1":"0",cached:formula)
        case "d": return try RowFormat.iso(v,cached:formula)
        case "e": return RowValue(kind:.error,raw:try RowValue.checked(v),cached:formula)
        case "n":
            if v.isEmpty { return .blank }
            let fmt=styles[style]
            guard fmt.id<164 else { throw DeskError("单元格缺少自定义数字格式。") }
            return try fmt.numeric(v,from1904:book.uses1904,cached:formula)
        default: throw DeskError("暂不支持这种单元格类型。")
        }
    }
}
