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

    @MainActor static func run() throws {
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
        let tree=BookmarkTree(try PDFEngine.load(result))
        try expect(tree.rows.map(\.page)==[0,0,1,1,3,4] && tree.rows.map(\.depth)==[0,1,1,2,1,0],"同页目标不能合并")
        try expect(tree.rows[0].mark.flags==3 && !tree.rows[0].mark.expanded &&
                   tree.rows[2].mark.destination?.values==[nil,325,1.25] &&
                   tree.rows[3].mark.destination?.values==[10,80,290,220],"保留样式、折叠和原始坐标")
        var choice=ExportOptions()
        choice.splitMode = .bookmarks
        func task(_ tool:Tool,_ sheets:[Sheet]) -> ExportJob {
            ExportJob(pages:sheets,tool:tool,options:choice,originals:[:])
        }
        try expect(task(.split,pages).groups.map(\.count)==[4,1],"默认按第一层分章")
        choice.bookmarkDepth=2
        let split=task(.split,pages)
        try expect(split.groups.map(\.count)==[1,2,1,1],"拆到第二层，相同页面不拆空文件")
        var names=[String]()
        let dir=try split.execute(to:f.root,ordered:{ names=$0 }) { _,_ in }
        let second=try PDFEngine.load(dir.appendingPathComponent(names[1]))
        try expect(BookmarkTree(second).rows.map(\.depth)==[0,1],"拆分保留分册内的父子跳转")
        let both=pages + (try PDFEngine.load(f.pdf("附页.pdf")))
        let combined=try task(.organize,both).execute(to:f("合并.pdf")) { _,_ in }
        try expect(try BookmarkTree(PDFEngine.load(combined)).rows.count==6,"普通合并保留目录")
        choice.bookmarkSources=true
        let headed=try task(.organize,both).execute(to:f("分组.pdf")) { _,_ in }
        try expect(try BookmarkTree(PDFEngine.load(headed)).rows.map(\.depth)==[0,1,2,2,3,2,1,0],"用文件名包住原目录")
        choice.clipToPixels=true
        var edited=pages
        edited[1].bookmarks[1].typed=true
        edited[1].bookmarks[1].title="公开"
        edited[1].chapterEdited=true
        let safe=try task(.outline,edited).execute(to:f("仅图片.pdf")) { _,_ in }
        try expect(try BookmarkTree(PDFEngine.load(safe)).rows.map(\.mark.title)==["公开"],"同页未改的书签不得泄漏")
        for bad in [true,false] {
            let url=f(bad ? "循环.pdf":"外链.pdf")
            try sample(url,loop:bad,external:!bad)
            let limited=try PDFEngine.load(url)
            try expect(limited[0].hiddenBookmarks>0,"跳过循环或外部动作")
        }
        let desk=Desk()
        defer { desk.reset() }
        desk.pages=pages
        desk.tool = .outline
        desk.select(1)
        let old=BookmarkTree(pages)
        let id=old.rows[3].id
        desk.renameBookmark(id,"小节 👀",continuing:false)
        desk.adjustBookmark(id,.outdent)
        var now=BookmarkTree(desk.pages)
        try expect(now.rows[3].mark.title=="小节 👀" && now.rows[3].depth==1,"提升一级")
        desk.adjustBookmark(id,.indent)
        now=BookmarkTree(desk.pages)
        try expect(now.rows[3].depth==2,"降低一级")
        let sectionID=now.rows[2].id
        desk.adjustBookmark(sectionID,.down)
        try expect(BookmarkTree(desk.pages).rows[4].id==id,"整章移动")
        desk.adjustBookmark(sectionID,.remove)
        try expect(BookmarkTree(desk.pages).rows[3].id==id,"删除父标题保留子项")
        desk.undo()
        desk.adjustBookmark(sectionID,.up)
        desk.adjustBookmark(id,.retarget(2))
        try expect(desk.index==2 && BookmarkTree(desk.pages).rows[3].page==2,"只改目标")
        let added=desk.addBookmark("同页",on:2,after:id)
        try expect(added != nil && BookmarkTree(desk.pages).rows[4].id==added,"同页添加书签")
        let changed=try taskForTest(desk.pages,to:f("层级.pdf"))
        try expect(try BookmarkTree(PDFEngine.load(changed)).rows[3].mark.title=="小节 👀","层级编辑写回")
        print("OK  three outline levels, named destinations, targetless branches and multiple entries on the same page")
    }
    private static func taskForTest(_ pages:[Sheet],to out:URL) throws -> URL {
        try ExportJob(pages:pages,tool:.outline,options:.init(),originals:[:]).execute(to:out) { _,_ in }
    }
}
