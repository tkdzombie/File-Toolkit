import Foundation

enum OfficeFile:String, CaseIterable {
    case pdf, doc, docx, rtf, odt, xls, xlsx, ods, ppt, pptx, odp

    enum Kind { case writer, calc, impress, fixed }
    var kind: Kind {
        switch self {
        case .doc, .docx, .rtf, .odt: return .writer
        case .xls, .xlsx, .ods: return .calc
        case .ppt, .pptx, .odp: return .impress
        case .pdf: return .fixed
        }
    }

    // https://help.libreoffice.org/latest/en-US/text/shared/guide/convertfilters.html
    var filter: String {
        let api: String
        switch self {
        case .pdf: return "pdf"
        case .doc: api = "MS Word 97"
        case .docx: api = "Office Open XML Text"
        case .rtf: api = "Rich Text Format"
        case .odt: api = "writer8"
        case .xls: api = "MS Excel 97"
        case .xlsx: api = "Calc Office Open XML"
        case .ods: api = "calc8"
        case .ppt: api = "MS PowerPoint 97"
        case .pptx: api = "Impress MS PowerPoint 2007 XML"
        case .odp: api = "impress8"
        }
        return rawValue + ":" + api
    }
}

enum OfficeFamily: String, CaseIterable, Codable {
    case modern = "Office 新版", legacy = "Office 97–2003", open = "OpenDocument"
    var name: String { self == .modern ? "Office" : self == .legacy ? "97-2003" : "ODF" }
    private var formats: [OfficeFile] {
        switch self {
        case .modern: return [.docx,.xlsx,.pptx]
        case .legacy: return [.doc,.xls,.ppt]
        case .open: return [.odt,.ods,.odp]
        }
    }
    func output(for format:OfficeFile) -> OfficeFile? { formats.first { $0.kind == format.kind } }
    var detail: String { formats.map { $0.rawValue.uppercased() }.joined(separator:" · ") }
}

extension ExportJob {
    func officeOutput(_ page:Sheet) -> OfficeFile? {
        if tool == .officeSlim || tool.readsOfficeDirectly {
            let input=original(page)
            let ext=input.pathExtension.lowercased()
            guard OfficeParts.extensions.contains(ext),page.source==input || page.convertedFrom?.0==input else { return nil }
            return OfficeFile(rawValue:ext)
        }
        guard let (url,_) = page.convertedFrom, original(page) == url,
              let file = OfficeFile(rawValue:url.pathExtension.lowercased()), file != .pdf else { return nil }
        if tool == .officeFormat { return options.officeFamily.output(for:file) }
        guard [.docx,.xlsx,.pptx,.rtf].contains(tool), let out = OfficeFile(rawValue:tool.rawValue),
              out.kind == file.kind else { return nil }
        return out
    }
    /// A removed, reordered, rotated, annotated or cropped page must never bring
    /// excluded content back by silently reusing the source Office document.
    func nativeOffice(_ batch:[Sheet]) -> OfficeFile? {
        guard let page = batch.first, let output = officeOutput(page), page.sourcePageCount == batch.count,
              batch.enumerated().allSatisfy({ i,item in
                  item.index == i && item.source == page.source && item.turns == 0 && !item.hasCrop && item.parentSource==nil &&
                  item.notes.isEmpty && item.correction == nil && item.tableCorrection == nil && !item.chapterEdited
              }) else { return nil }
        return output
    }
    func validateOffice() throws {
        guard !pages.isEmpty, pages.allSatisfy({ officeOutput($0) != nil }) else {
            throw DeskError("请导入 Word、Excel、PPT、RTF 或 OpenDocument 原件。")
        }
        guard bySource.allSatisfy({ nativeOffice($0) != nil }) else {
            throw DeskError("格式互转需要完整原件。请撤销页面调整，或用“转 Word”等工具按当前页面导出。")
        }
    }

    func prepareOffice(_ batches:[[Sheet]],in staging:URL) throws -> [UUID:URL] {
        if tool == .officeFormat { try validateOffice() }
        else {
            guard options.preserveOffice, !options.forceOCR, !tablesOnly, [.docx,.xlsx,.pptx,.rtf].contains(tool),
                  tool != .docx || options.wordLayout == .flow else { return [:] }
        }
        var queued = [OfficeFile:[WordConverter.Conversion]]()
        var ready = [UUID:URL]()
        for batch in batches {
            try Task.checkCancellation()
            guard let first = batch.first, let format = nativeOffice(batch) else { continue }
            guard wholeDocument(batch) != nil else { throw DeskError("预览已失效，请重新导入原件。") }
            let input = original(first)
            let output = staging.appendingPathComponent(UUID().uuidString + "." + format.rawValue)
            if input.pathExtension.lowercased() == format.rawValue {
                try FileManager.default.copyItem(at:input,to:output)
            } else {
                queued[format,default:[]].append(.init(source:input,target:output))
            }
            ready[first.id] = output
        }
        for format in OfficeFile.allCases {
            guard let jobs = queued[format] else { continue }
            for i in stride(from:0,to:jobs.count,by:12) {
                try WordConverter.convert(Array(jobs[i..<min(i+12,jobs.count)]),format:format)
            }
        }
        return ready
    }
}
