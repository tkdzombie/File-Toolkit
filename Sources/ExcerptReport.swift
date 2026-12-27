import AppKit

struct ExcerptOptions:Equatable,Codable {
    enum Format:String,CaseIterable,Codable {
        case docx,xlsx,txt
        var title:String {
            switch self {
            case .docx: return "Word"
            case .xlsx: return "Excel"
            case .txt: return "TXT"
            }
        }
    }
    enum Filter:String,CaseIterable,Codable {
        case all="全部", marked="划线高亮", noted="有备注"
        func includes(_ entry:Excerpt) -> Bool {
            self == .all || (self == .marked ? entry.marked : !entry.comment.isEmpty)
        }
    }
    var format=Format.docx
    var filter=Filter.all
    var credit=false
    var pictures=false
}

extension Excerpt {
    var bodyText:String { marked && quote.isEmpty ? "（图像区域）" : quote }
}

struct ExcerptReport {
    struct Section {
        let page:Sheet
        let file:String
        let entries:[Excerpt]
        var position:String { page.insertedBlank ? "插入页" : "第 \(page.originalIndex+1) 页" }
    }
    let sections:[Section]
    let count:Int
    let options:ExcerptOptions
    init(_ job:ExportJob,progress:(Int,Int)->Void) throws {
        let options=job.options.excerpts
        self.options=options
        let documents=PDFEngine.Documents()
        var groups=[Section]()
        var size=0,items=0
        for (offset,page) in job.pages.enumerated() {
            try Task.checkCancellation()
            try autoreleasepool {
                let records=try Excerpt.read(page,documents:documents).filter(options.filter.includes)
                guard !records.isEmpty else { return }
                items+=records.count
                for item in records { size+=item.quote.utf8.count+item.comment.utf8.count+item.author.utf8.count }
                guard items<=100_000,size<=64*1024*1024 else { throw DeskError("批注太多，请分段导出。") }
                groups.append(Section(page:page,file:page.sourceLabel(job.original(page)),entries:records))
            }
            progress(offset+1,job.pages.count)
        }
        guard !groups.isEmpty else { throw DeskError("所选页面中没有可导出的批注。可先在“合并整理”中选字高亮。") }
        sections=groups
        count=items
    }

    func excel(to path:URL) throws {
        let title=["文件","原页码","标记","摘录","备注"]
        var table=[options.credit ? title+["批注人","批注时间"] : title]
        let clock=ISO8601DateFormatter()
        for section in sections {
            try Task.checkCancellation()
            for entry in section.entries {
                let page=section.page.insertedBlank ? "插入页" : String(section.page.originalIndex+1)
                var row=[section.file,page,entry.title,entry.bodyText,entry.comment]
                if options.credit { row+=[entry.author,entry.date.map { clock.string(from:$0) } ?? ""] }
                table.append(row)
            }
        }
        try OfficeWriter.workbook([table],to:path,collected:true,filterHeader:true)
    }

    func text(to path:URL) throws {
        var lines=[String]()
        for section in sections {
            try Task.checkCancellation()
            lines.append(section.file+"    /    "+section.position)
            for item in section.entries {
                let author=options.credit && !item.author.isEmpty ? " · "+item.author : ""
                lines.append("【"+item.title+author+"】"+item.bodyText)
                if !item.comment.isEmpty { lines.append(item.comment) }
            }
            lines.append("")
        }
        try lines.joined(separator:"\n").write(to:path,atomically:true,encoding:.utf8)
    }
}

extension ExportJob {
    func exportExcerpts(to path:URL,progress:(Int,Int)->Void) throws {
        let report=try ExcerptReport(self,progress:progress)
        switch report.options.format {
        case .docx: try report.word(to:path)
        case .xlsx: try report.excel(to:path)
        case .txt: try report.text(to:path)
        }
    }
}
