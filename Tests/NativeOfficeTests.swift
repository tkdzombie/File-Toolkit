import Foundation
import PDFKit

enum NativeOfficeTests {
    static func create(_ f:TestFiles) throws -> (ExportJob,URL) {
        let office = try ["odt","ods","odp"].map { try OpenFormatTests.odf($0, f) }
        let source = try Imported.read(office,in:f("previews")) { _ in }
        let job = ExportJob(pages:source.pages,tool:.officeFormat,options:.init(),originals:source.originals)
        return (job,try job.execute(to:f.root) { _,_ in })
    }
    static func run() throws {
        let f = try TestFiles()
        defer { f.clean() }
        let (job,dir) = try create(f)
        let paths = ["docx","xlsx","pptx"].map { dir.appendingPathComponent("测试." + $0) }
        try expect(job.groups.count == 3 && job.producesFolder,"各文件独立且混合类型")
        try expect(try officePart(paths[0],"word/document.xml").contains("Report 516"),"DOCX 有可编辑正文")
        let xml = try officePart(paths[1],"xl/worksheets/sheet1.xml")
        try expect(xml.contains("1+2</f>"),"转表格后公式丢失 \(xml.prefix(1400))")
        try expect(try officePart(paths[2],"ppt/slides/slide1.xml").contains("Report 518"),"PPTX 保留文字对象")
        print("OK  native conversion of mixed ODF to Word, Excel formula, editable PowerPoint")
        let sheet = job.pages.first { job.original($0).pathExtension == "ods" }!
        var opts = ExportOptions()
        func save(_ page:Sheet, _ tool:Tool) throws -> URL {
            let job = ExportJob(pages:[page],tool:tool,options:opts,originals:job.originals)
            return try job.execute(to:f(UUID().uuidString + "." + job.suffix)){ _,_ in }
        }
        let modern = try save(sheet,.xlsx)
        try expect(try officePart(modern,"xl/worksheets/sheet1.xml").contains("1+2</f>"),"普通转 Excel 入口也应保留公式")
        var crop = sheet
        crop.crop = CGRect(x:0,y:0,width:0.8,height:1)
        try reject("裁剪不能被忽略") { _ = try save(crop,.officeFormat) }
        try expect(try !officePart(save(crop,.xlsx),"xl/worksheets/sheet1.xml").contains("1+2</f>"),"预览编辑后的 XLSX 按页面重新提取")
        opts.preserveOffice = false
        try expect(try !officePart(save(sheet,.xlsx),"xl/worksheets/sheet1.xml").contains("1+2</f>"),"支持按可见内容重建")
        let imported = try Imported.read(paths,in:f("round")) { _ in }
        opts.officeFamily = .legacy
        let old = ExportJob(pages:imported.pages,tool:.officeFormat,options:opts,originals:imported.originals)
        let legacy = try old.execute(to:f.root) { _,_ in }
        let legacyDocs = ["doc","xls","ppt"].map { legacy.appendingPathComponent("测试." + $0) }
        let info = try Imported.read(legacyDocs,in:f("legacy")) { _ in }
        try expect(info.pages.count == 3,"旧格式实际回读")
        opts.officeFamily = .open
        let current = ExportJob(pages:info.pages,tool:.officeFormat,options:opts,originals:info.originals)
        let back = try current.execute(to:f.root) { _,_ in }
        for (i,ext) in ["odt","ods","odp"].enumerated() {
            let content = try officePart(back.appendingPathComponent("测试." + ext),"content.xml")
            try expect(content.contains("Report \(516+i)"),"往返后内容错误 \(ext)")
            if ext == "ods" { try expect(content.contains("1+2"),"旧格式往返丢失公式") }
        }
        print("OK  per-tool preservation, edited previews, legacy Office→ODF round trip, formulas and rejected incompatible inputs")
    }
}
