import Foundation

enum RowShade:Int {
    case normal=0,header=2,green,red,amber,grey,stripe
}
extension RowReport.Sheet {
    func shade(_ row:Int,_ col:Int) -> RowShade {
        guard let mark=marked[row] else { return .normal }
        if changes[row]?.contains(col)==true { return .amber }
        switch mark {
        case .added:return col==0 ? .green:.normal
        case .removed:return col==0 ? .red:.normal
        case .changed:return col==0 ? .amber:.normal
        case .same:return col==0 ? .grey:.normal
        case .found:return col==headers.count-1 ? .green:.normal
        case .absent:return col==headers.count-1 ? .red:.normal
        }
    }
}

struct RowStyles {
    private struct Entry:Hashable {
        let format:RowFormat
        let shade:RowShade
        let wrap:Bool
        let right:Bool
    }
    private var ids=[Entry:Int]()
    private let formats=PartXML("numFmts")
    private let styles=PartXML("cellXfs")
    private var custom=[String:Int]()

    init() throws {
        styles.children.append(PartXML("xf",["numFmtId":"0","fontId":"0","fillId":"0","borderId":"0","xfId":"0"]))
        _=try index(RowFormat(),shade:.header,wrap:false)
    }

    mutating func index(_ format:RowFormat,shade:RowShade,wrap:Bool,right:Bool=false) throws -> Int {
        let entry=Entry(format:format,shade:shade,wrap:wrap,right:right)
        if let id=ids[entry] { return id }
        var number=format.id
        if let code=format.custom {
            if let i=custom[code] { number=i }
            else {
                guard custom.count<200,code.utf16.count<=255 else { throw DeskError("自定义数字格式过多或过长，请精简格式。") }
                number=164+custom.count
                custom[code]=number
                formats.children.append(PartXML("numFmt",["numFmtId":String(number),"formatCode":code]))
            }
        }
        let font=shade == .header ? "1":"0"
        var attrs=["numFmtId":String(number),"fontId":font,"fillId":String(shade.rawValue),"borderId":"0","xfId":"0",
                   "applyAlignment":"1","applyNumberFormat":"1"]
        if shade != .normal { attrs["applyFill"]="1";attrs["applyFont"]="1" }
        var align=["vertical":"center","horizontal":right ? "right":"left","indent":"1"]
        if wrap { align["wrapText"]="1" }
        let style=PartXML("xf",attrs,[PartXML("alignment",align)])
        let i=styles.children.count
        styles.children.append(style)
        ids[entry]=i
        return i
    }

    func xml() -> PartXML {
        func list(_ name:String,_ children:[PartXML]) -> PartXML {
            PartXML(name,["count":String(children.count)],children)
        }
        let root=PartXML("styleSheet",["xmlns":BookParts.ns])
        if !formats.children.isEmpty { root.children.append(list("numFmts",formats.children)) }
        func font(_ color:String,bold:Bool) -> PartXML {
            let items=[PartXML("sz",["val":"11"]),PartXML("color",["rgb":color]),PartXML("name",["val":"Calibri"])]
            return PartXML("font",[:],(bold ? [PartXML("b")]:[])+items)
        }
        root.children.append(list("fonts",[font("FF253449",bold:false),font("FFFFFFFF",bold:true)]))
        var fills=["none","gray125"].map { PartXML("fill",[:],[PartXML("patternFill",["patternType":$0])]) }
        for rgb in ["FF146B5D","FFCCF2DF","FFFFDCDC","FFFFE7A8","FFEBEEF5","FFF0F5F7"] {
            let colors=[PartXML("fgColor",["rgb":rgb]),PartXML("bgColor",["indexed":"64"])]
            fills.append(PartXML("fill",[:],[PartXML("patternFill",["patternType":"solid"],colors)]))
        }
        root.children.append(list("fills",fills))
        root.children.append(list("borders",[PartXML("border",[:],["left","right","top","bottom","diagonal"].map { PartXML($0) })]))
        root.children.append(list("cellStyleXfs",[PartXML("xf",["numFmtId":"0","fontId":"0","fillId":"0","borderId":"0"])]))
        root.children.append(list("cellXfs",styles.children))
        root.children.append(list("cellStyles",[PartXML("cellStyle",["name":"Normal","xfId":"0","builtinId":"0"])]))
        return root
    }
}
