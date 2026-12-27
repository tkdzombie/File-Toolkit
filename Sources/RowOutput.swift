import Foundation

/// Create fresh XLSX data sheets. Never copy relationships, auxiliary
/// sheets, formulas, metadata or cached data outside the selected area.
enum RowOutput {
    private static let mime="application/vnd.openxmlformats-officedocument.spreadsheetml."
    private static let invalid=DeskError("汇总结果无效，请重新检查范围或列名。")

    static func write(_ report:RowReport,to file:URL,values:Bool=false,index:Int?=nil,
                      progress:(Int,Int)->Void={ _,_ in }) throws {
        try Task.checkCancellation()
        guard values || report.formulas==0 else { throw DeskError("请先确认使用已保存的计算结果。") }
        guard file.pathExtension.lowercased()=="xlsx",!report.sheets.isEmpty else { throw invalid }
        let selected:[RowReport.Sheet]
        if let index {
            guard report.sheets.indices.contains(index) else { throw invalid }
            selected=[report.sheets[index]]
        } else { selected=report.sheets }
        let main="xl/workbook.xml",p=OPCOutput()
        let sheets=PartXML("sheets"),defined=PartXML("definedNames")
        let views=PartXML("bookViews",[:],[PartXML("workbookView",["activeTab":"0"])])
        let book=PartXML("workbook",["xmlns":BookParts.ns,"xmlns:r":OfficeWriter.rel],[views,sheets,defined])
        try p.relate("",[OfficeLink("rId1","officeDocument",main)])
        var links=[OfficeLink](),styles=try RowStyles(),names=Set<String>()
        for (i,sheet) in selected.enumerated() {
            try Task.checkCancellation()
            progress(i+1,selected.count)
            let n=String(i+1),id="rId"+n,name=sheet.name,path="worksheets/sheet"+n+".xml"
            guard RowReport.tabName(name,existing:&names)==name else { throw invalid }
            sheets.children.append(PartXML("sheet",["name":name,"sheetId":n,"r:id":id]))
            let title="'"+name.replacingOccurrences(of:"'",with:"''")+"'!"
            defined.children.append(PartXML("definedName",["name":"_xlnm.Print_Titles","localSheetId":String(i)],text:title+"$1:$1"))
            let filter="$A$1:$"+OfficeWriter.column(sheet.headers.count-1)+"$"+String(sheet.rows.count+1)
            defined.children.append(PartXML("definedName",["name":"_xlnm._FilterDatabase","hidden":"1","localSheetId":String(i)],text:title+filter))
            links.append(OfficeLink(id,"worksheet",path))
            try autoreleasepool {
                let bytes=try page(sheet,styles:&styles)
                try p.add("xl/"+path,type:mime+"worksheet+xml",xmlBytes:bytes)
            }
        }
        links.append(OfficeLink("rId"+String(links.count+1),"styles","styles.xml"))
        try p.relate(main,links)
        try p.add(main,type:mime+"sheet.main+xml",xml:book)
        try p.add("xl/styles.xml",type:mime+"styles+xml",xml:styles.xml())
        try p.write(to:file)
    }

    private static func page(_ sheet:RowReport.Sheet,styles:inout RowStyles) throws -> Data {
        let count=sheet.headers.count
        guard count>0,count<=16384,sheet.rows.count<1048576 else { throw invalid }
        let span="A1:"+OfficeWriter.column(count-1)+String(sheet.rows.count+1)
        let cols=sheet.headers.indices.map(OfficeWriter.column)
        var xml="""
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <worksheet xmlns="\(BookParts.ns)"><sheetPr><pageSetUpPr fitToPage="1"/></sheetPr>
        <dimension ref="\(span)"/><sheetViews><sheetView workbookViewId="0"><pane ySplit="1" topLeftCell="A2" activePane="bottomLeft" state="frozen"/>
        <selection pane="bottomLeft" activeCell="A2" sqref="A2"/></sheetView></sheetViews>
        <sheetFormatPr defaultRowHeight="20"/><cols>
        """
        func width(_ s:String) -> Int {
            var n=0,w=0
            for c in s.unicodeScalars.prefix(128) {
                if c=="\r" || c=="\n" { w=max(w,n);n=0 }
                else { n+=c.isASCII ? 1:2 }
            }
            return max(n,w)
        }
        var widths=sheet.headers.map { max(12,width($0)+7) }
        for row in sheet.rows.prefix(300) {
            guard row.count==count else { throw invalid }
            for (i,value) in row.enumerated() {
                let padding=value.kind == .number ? 6:4
                widths[i]=max(widths[i],width(value.display)+padding)
            }
        }
        for i in cols.indices {
            xml+="<col min=\"\(i+1)\" max=\"\(i+1)\" width=\"\(min(52,widths[i]))\" customWidth=\"1\"/>"
        }
        xml+="</cols><sheetData><row r=\"1\" ht=\"26\" customHeight=\"1\">"
        for (col,header) in zip(cols,sheet.headers) {
            xml+="<c r=\"\(col)1\" s=\"1\" t=\"inlineStr\">\(try OfficeWriter.inlineText(header))</c>"
        }
        xml+="</row>"
        let limit=96*1024*1024
        for (r,row) in sheet.rows.enumerated() {
            if r & 127==0 { try Task.checkCancellation() }
            guard row.count==count else { throw invalid }
            let rn=String(r+2)
            var lines=1,content=""
            for (c,value) in row.enumerated() {
                let shade=sheet.shade(r,c)
                if value.empty && shade == .normal && r.isMultiple(of:2) { continue }
                let visible=max(8,min(52,widths[c])-3)
                let long=value.kind == .text && value.raw.utf8.count>=visible && width(value.raw)>visible
                let wrap=value.kind == .text && (long || value.raw.utf8.contains(10) || value.raw.utf8.contains(13))
                if wrap {
                    let logical=value.raw.utf8.lazy.filter { $0==10 }.count+1
                    lines=max(lines,min(18,logical+(long ? width(value.raw)/visible:0)))
                }
                let alternate=shade == .normal && !r.isMultiple(of:2)
                let fmt=try styles.index(value.format,shade:alternate ? .stripe:shade,wrap:wrap,right:value.kind == .number)
                let attr=fmt==0 ? "":" s=\"\(fmt)\""
                let prefix="<c r=\"\(cols[c])\(rn)\""+attr
                switch value.kind {
                case .blank:content+=prefix+"/>"
                case .text:
                    content+=prefix+" t=\"inlineStr\">"+(try OfficeWriter.inlineText(value.raw))+"</c>"
                case .missing:throw DeskError("有公式尚未重算。")
                case .number,.boolean,.date,.error:
                    let t:String
                    switch value.kind {
                    case .boolean:t="b"
                    case .date:t="d"
                    case .error:t="e"
                    default:t="n"
                    }
                    content+=prefix+" t=\""+t+"\"><v>"+(try OfficeWriter.escaped(value.raw))+"</v></c>"
                }
                guard xml.utf8.count+content.utf8.count+1024<limit else { throw RowTable.sizeIssue }
            }
            let height=lines>1 ? " ht=\"\(19*lines)\" customHeight=\"1\"":""
            xml+="<row r=\""+rn+"\""+height+">"+content+"</row>"
        }
        let landscape=count>=6 || widths.reduce(0,+)>95
        let orientation=landscape ? "landscape":"portrait"
        let perPage=landscape ? 138:94
        let fit=max(1,(widths.reduce(0){ $0+min(52,$1) }+perPage-1)/perPage)
        xml+="""
        </sheetData><autoFilter ref="\(span)"/>
        <pageMargins left="0.35" right="0.35" top="0.6" bottom="0.6" header="0.25" footer="0.25"/>
        <pageSetup paperSize="9" orientation="\(orientation)" fitToWidth="\(fit)" fitToHeight="0"/>
        <headerFooter><oddFooter>&amp;L&amp;A&amp;R&amp;P / &amp;N</oddFooter></headerFooter></worksheet>
        """
        return Data(xml.utf8)
    }
}
