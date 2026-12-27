import Foundation

/// Parse only one row at a time. Sheet dimensions can describe a million
/// empty rows or omit cells. Use the actual A1 addresses in sheetData.
final class RowSheet:NSObject,XMLParserDelegate {
    private var grid:RowGrid
    private let values:RowCells
    private let budget:RowBook.Budget
    private let invalid=DeskError("工作表中的行列坐标、格式或单元格内容无效。")
    private var error:Error?
    private var stack=[String]()
    private var dataSeen=false
    private var hidden=IndexSet()
    private var columnStyles=[Int:Int]()
    private var line=RowGrid.Line(number:0,cells:[:])
    private var column = -1
    private var hiddenRow=false
    private var defaultHidden=false
    private var rowStyle:Int?
    private var inCell=false
    private var style=0
    private var type=""
    private var formula=false
    private var raw:String?
    private var capture=false
    private var nodeCount=0

    init(_ grid:RowGrid,values:RowCells,budget:RowBook.Budget) {
        self.grid=grid
        self.values=values
        self.budget=budget
    }

    func read(_ path:String) throws -> RowGrid {
        try Task.checkCancellation()
        let zip=values.book.input.package
        guard let size=zip.bytes(path),size<=96*1024*1024 else { throw DeskError("工作表太大，请拆成较小的文件。") }
        let data=try zip.read(path)
        guard let s=String(data:data,encoding:.utf8),!s.contains("\0"),
              !s.contains("<!DOCTYPE"),!s.contains("<!ENTITY") else { throw invalid }
        let parser=XMLParser(data:data)
        parser.shouldProcessNamespaces=true
        parser.shouldResolveExternalEntities=false
        parser.externalEntityResolvingPolicy = .never
        parser.delegate=self
        let ok=parser.parse()
        try Task.checkCancellation()
        if let error { throw error }
        guard ok,stack.isEmpty,dataSeen else { throw invalid }
        grid.hiddenColumns=hidden.count
        return grid
    }

    @inline(__always) private func integer(_ text:String?,_ fallback:Int) throws -> Int {
        guard let text else { return fallback }
        guard let result=Int(text),result>=0 else { throw invalid }
        return result
    }
    private func flag(_ text:String?) throws -> Bool {
        switch text {
        case nil,"0","false","off":return false
        case "1","true","on":return true
        default:throw invalid
        }
    }
    private func begin(_ name:String,ns:String?,_ attrs:[String:String]) throws {
        nodeCount+=1
        if nodeCount & 255==0 { try Task.checkCancellation() }
        guard stack.count<96,attrs.count<=512,nodeCount<6_000_000 else { throw invalid }
        let parent=stack.last
        stack.append(name)
        if parent==nil {
            guard name=="worksheet",ns==BookParts.ns else { throw invalid }
        } else if stack.count==2 {
            switch name {
            case "sheetData":
                guard !dataSeen,ns==BookParts.ns else { throw invalid }
                dataSeen=true
            case "sheetFormatPr":
                guard !dataSeen,ns==BookParts.ns else { throw invalid }
                defaultHidden=try flag(attrs["zeroHeight"]) || attrs["defaultRowHeight"].flatMap(Double.init)==0
            case "sheetProtection","protectedRanges": throw DeskError("工作表“\(grid.name)”有编辑保护。")
            case "oleObjects","controls": throw DeskError("工作表“\(grid.name)”含特殊控件或嵌入对象。")
            case "cols": guard !dataSeen else { throw invalid }
            default:break
            }
        } else if stack.count==3,parent=="cols",name=="col" {
            let min=try integer(attrs["min"],0),max=try integer(attrs["max"],0)
            guard min>0,min<=max,max<=16384,ns==BookParts.ns else { throw invalid }
            let range=(min-1)..<max
            if try flag(attrs["hidden"]) || attrs["width"].flatMap(Double.init)==0 { hidden.insert(integersIn:range) }
            if let s=attrs["style"] {
                let style=try integer(s,0)
                for i in range {
                    guard columnStyles.updateValue(style,forKey:i)==nil else { throw invalid }
                }
            }
        } else if stack.count==3,parent=="mergeCells",name=="mergeCell" {
            guard let ref=attrs["ref"],grid.merged.count<100_000 else { throw invalid }
            grid.merged.append(try CellSpan(ref))
        } else if stack[1]=="sheetData" {
            if stack.count<=5 { guard ns==BookParts.ns else { throw invalid } }
            switch stack.count {
            case 3:
                let number=try integer(attrs["r"],line.number+1)
                guard name=="row",number>line.number,number<=1_048_576 else { throw invalid }
                line=RowGrid.Line(number:number,cells:[:])
                column = -1
                let height=attrs["ht"].flatMap(Double.init)
                hiddenRow=try flag(attrs["hidden"]) || height==0 ||
                    (defaultHidden && attrs["hidden"]==nil && height==nil)
                if hiddenRow { grid.hiddenRows+=1 }
                rowStyle=try attrs["s"].map { try integer($0,0) }
            case 4:
                if name=="extLst" { return }
                guard name=="c" else { throw invalid }
                var next=column+1
                if let ref=attrs["r"] {
                    let point=try CellSpan.address(ref)
                    guard point.row==line.number else { throw invalid }
                    next=point.col
                }
                guard next>column,next<16384 else { throw invalid }
                column=next
                inCell = !hiddenRow && !hidden.contains(column)
                if inCell {
                    type=attrs["t"] ?? "n"
                    style=try integer(attrs["s"],rowStyle ?? columnStyles[next] ?? 0)
                    raw=nil
                    formula=false
                }
            case 5 where inCell:
                switch name {
                case "v": guard raw==nil,type != "inlineStr" else { throw invalid };raw="";capture=true
                case "is": guard raw==nil,type=="inlineStr" else { throw invalid };raw=""
                case "f": guard !formula else { throw invalid };formula=true
                case "extLst": break
                default: throw invalid
                }
            default:
                if inCell,name=="t",stack[4]=="is",ns==BookParts.ns,
                   stack.count==6 || (stack.count==7 && parent=="r") { capture=true }
            }
        }
    }

    func parser(_ parser:XMLParser,didStartElement name:String,namespaceURI:String?,
                qualifiedName:String?,attributes:[String:String]=[:]) {
        do { try begin(name,ns:namespaceURI,attributes) }
        catch { self.error=error;parser.abortParsing() }
    }
    func parser(_ parser:XMLParser,foundCharacters text:String) {
        guard capture else { return }
        raw?.append(text)
        if (raw?.utf8.count ?? 0)>32767*8 { error=invalid;parser.abortParsing() }
    }
    func parser(_ parser:XMLParser,foundCDATA data:Data) {
        guard let s=String(data:data,encoding:.utf8) else { error=invalid;parser.abortParsing();return }
        self.parser(parser,foundCharacters:s)
    }
    func parser(_ parser:XMLParser,didEndElement name:String,namespaceURI:String?,qualifiedName:String?) {
        do {
            guard stack.last==name else { throw invalid }
            if capture && (name=="t" || name=="v") { capture=false }
            if inCell,stack.count==4,name=="c" {
                if try values.masked(style) {
                    if formula || raw?.isEmpty==false { grid.hiddenCells+=1 }
                    inCell=false
                    stack.removeLast()
                    return
                }
                let value=try values.cell(type:type,style:style,value:raw,formula:formula)
                if !value.empty || value.cached {
                    try budget.reserve(value)
                    line.cells[column]=value
                }
                inCell=false
            } else if stack.count==3,name=="row",stack[1]=="sheetData",!line.cells.isEmpty {
                try budget.reserve(nil)
                grid.lines.append(line)
            }
            stack.removeLast()
        } catch { self.error=error;parser.abortParsing() }
    }
}
