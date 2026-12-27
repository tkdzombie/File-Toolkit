import Foundation

/// A sheet may have its own comments, note shapes, cell hyperlinks,
/// DrawingML resources and named tables. Keep part-local relationship
/// identifiers. References inside chart series use workbook-level names.
final class BookDrawings {
    private let output:OPCOutput
    private var serial=0,tableCount=0
    private let mime="application/vnd.openxmlformats-officedocument."

    init(_ output:OPCOutput) { self.output=output }

    func write(_ sheet:PartXML,index:Int,to destination:String,source book:BookParts,
               refs:BookReferences,styles:BookStyles.Import,assets:OfficeResources) throws {
        let src=book.input,from=book.tabs[index].path
        assets.chartFormula={ try refs.formula($0,sheet:index) }
        var outgoing=[OfficeLink]()
        let invalid=DeskError("工作表含特殊对象、控件或外部数据，无法完整拆合。")
        var used=Set<String>()
        sheet.visit { item in
            if let id=item["r:id"] { used.insert(id) }
        }
        for item in try src.links(from) {
            try Task.checkCancellation()
            if item.role=="hyperlink" {
                if used.contains(item.id) { outgoing.append(try item.hyperlink(item.id)) }
                continue
            }
            if item.role=="printerSettings" {
                // Machine-specific printer data does not travel. The print
                // area, margins, paper and orientation stay in the sheet.
                for setup in sheet.descendants("pageSetup") where setup["r:id"]==item.id { setup["r:id"]=nil }
                continue
            }
            let path=try item.path(in:from)
            guard path.hasPrefix("xl/") else { throw invalid }
            if !used.contains(item.id),["table","drawing","vmlDrawing"].contains(item.role) { continue }
            let target:String
            switch item.role {
            case "comments","drawing","vmlDrawing":
                serial+=1
                let xml:PartXML
                switch item.role {
                case "comments":
                    target="xl/comments\(serial).xml"
                    xml=try src.xml(path,expect:"comments")
                    try styles.applyColors(xml)
                case "vmlDrawing":
                    target="xl/drawings/vmlDrawing\(serial).vml"
                    xml=try src.xml(path,expect:"xml")
                    try xml.visit { node in
                        if let kind=node["ObjectType"],kind != "Note" { throw invalid }
                    }
                default:
                    target="xl/drawings/drawing\(serial).xml"
                    xml=try src.xml(path)
                }
                var local=[OfficeLink]()
                for part in try src.links(path) {
                    local.append(try assets.redirect(part,from:path,to:target))
                }
                try xml.checkRelationships(local)
                try output.add(target,type:src.type(path),xml:xml)
                try output.relate(target,local)
            case "table":
                guard let original=book.tables.first(where:{ $0.path==path && $0.sheet==index }),
                      let name=refs.tableNames[path] else { throw invalid }
                let table=original.xml.copy()
                tableCount+=1
                target="xl/tables/table\(tableCount).xml"
                table["id"]=String(tableCount)
                table["name"]=name
                table["displayName"]=name
                try table.visit { node in
                    try styles.update(node)
                    if ["calculatedColumnFormula","totalsRowFormula"].contains(node.name) {
                        node.text=try refs.formula(node.text,sheet:index)
                    }
                    if node["xr:uid"] != nil { node["xr:uid"]=nil }
                }
                try table.checkRelationships([])
                try output.add(target,type:mime+"spreadsheetml.table+xml",xml:table)
            case "image": target=try assets.copy(path,role:"image")
            default: throw invalid
            }
            outgoing.append(OfficeLink(item.id,item.type,OfficeLink.relative(target,to:destination)))
        }
        try sheet.checkRelationships(outgoing)
        try output.relate(destination,outgoing)
        try output.add(destination,type:mime+"spreadsheetml.worksheet+xml",xml:sheet)
    }
}
