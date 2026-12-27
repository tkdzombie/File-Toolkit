import AppKit
import PDFKit

enum BookmarkTests {
    // No PDFKit writer. Exercise named and explicit destinations, a closed
    // branch with no target of its own, two entries on one page, and style.
    static func sample(_ file:URL,loop:Bool=false,external:Bool=false) throws {
        var objects=[
            "<< /Type /Catalog /Pages 2 0 R /Outlines 8 0 R /Names << /Dests 15 0 R >> /Dests << /end [7 0 R /FitB] >> >>",
            "<< /Type /Pages /Count 5 /Kids [3 0 R 4 0 R 5 0 R 6 0 R 7 0 R] >>"
        ]
        for _ in 0..<5 { objects.append("<< /Type /Page /Parent 2 0 R /MediaBox [0 0 320 500] /Resources << >> >>") }
        objects += [
            "<< /Type /Outlines /First 9 0 R /Last 14 0 R /Count 2 >>",
            "<< /Title (Report) /First 10 0 R /Last 13 0 R /Parent 8 0 R /Next 14 0 R /Count -4 /C [0.1 0.5 0.9] /F 3 >>",
            "<< /Title (Introduction) /Parent 9 0 R /Next 11 0 R /Dest [3 0 R /Fit] >>",
            "<< /Title (Results) /Parent 9 0 R /Prev 10 0 R /Next 13 0 R /First 12 0 R /Last 12 0 R /Count 1 /A << /S /GoTo /D (results) >> >>",
            "<< /Title (Subsection) /Parent 11 0 R /Dest [4 0 R /FitR 10 80 290 220] >>",
            "<< /Title (Details) /Parent 9 0 R /Prev 11 0 R /Dest [6 0 R /FitH 464] \(loop ? "/Next 10 0 R":"") >>",
            "<< /Title (Appendix) /Parent 8 0 R /Prev 9 0 R \(external ? "/A << /S /URI /URI (https://example.org) >>":"/Dest /end") >>",
            "<< /Kids [16 0 R] >>",
            "<< /Limits [(results) (results)] /Names [(results) << /D [4 0 R /XYZ null 325 1.25] >>] >>"
        ]
        try FormTests.writePDF(objects,to:file)
    }

    static func run() throws {
        let f=try TestFiles()
        defer { f.clean() }
        let source=f("手册.pdf")
        try sample(source)
        let pages=try PDFEngine.load(source)
        let job=ExportJob(pages:pages,tool:.outline,options:.init(),originals:[:])
        let result=try job.execute(to:f("书签.pdf")) { _,_ in }
        let doc=try PDFEngine.openPDF(result)
        guard let root=doc.outlineRoot,root.numberOfChildren==2,
              let group=root.child(at:0),group.label=="Report",group.numberOfChildren==3,
              let section=group.child(at:1),section.numberOfChildren==1,section.label=="Results",
              section.child(at:0)?.label=="Subsection",root.child(at:1)?.label=="Appendix" else {
            throw DeskError("三层书签应完整回读，同页标题和无目标的分组均应保留")
        }
        try expect(section.destination?.page==doc.page(at:1),"命名目的地")
        print("OK  three outline levels, named destinations, targetless branches and multiple entries on the same page")
    }
}
