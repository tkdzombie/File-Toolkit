import PDFKit

enum RevisitTests {
    @MainActor static func run() async throws {
        let f=try TestFiles()
        let desk=Desk()
        defer { f.clean(); desk.cleanup() }
        let input=try ExcerptTests.annotated(f)
        let source=try Data(contentsOf:input)
        desk.load([input],as:.highlights)
        try await BatchTests.wait(desk)
        let original=desk.pages
        let first=try Excerpt.read(original[0])
        guard let sticky=first.first(where:{ $0.title=="便笺" }) else { throw DeskError("缺少便笺") }
        desk.editImported(sticky)
        guard let id=desk.importedDraft?.id else { throw DeskError("不能编辑便笺") }
        desk.updateImported(first[0],text:nil,draftID:id)
        desk.importedDraft=nil
        desk.updateImported(sticky,text:"取消的修改",draftID:id)
        try expect(desk.busy==nil && desk.history.isEmpty,"撤销草稿与过期选择")
        desk.editImported(sticky)
        desk.updateImported(sticky,text:"",draftID:desk.importedDraft?.id)
        try await BatchTests.wait(desk)
        try expect(desk.importedDraft?.issue != nil && desk.history.isEmpty,"空便笺不能保存")
        desk.rangeAnchor=original[1].id
        desk.updateImported(sticky,text:"更新\n第二行 🖇",draftID:desk.importedDraft?.id)
        try await BatchTests.wait(desk)
        try expect(desk.error==nil && desk.history.count==1 && desk.pages.count==2,desk.error ?? "应复制文档进行修订")
        let result=desk.pages[0]
        try expect(desk.importedDraft==nil && desk.excerptFocus?.id.position==sticky.id.position &&
                   desk.rangeAnchor==desk.pages[1].id,"保存后保留所选批注和范围锚点")
        try expect(result.source==desk.pages[1].source && result.source != input && desk.original(result)==input,
                   "完整 PDF 使用同一个工作副本")
        let stage=try Excerpt.read(result)
        try expect(stage.map(\.comment)==["=2+2","更新\n第二行 🖇"] && stage[1].author.isEmpty,"只改一条且不冒用原批注人 \(stage.map(\.comment))")
        desk.updateImported(sticky,text:"过期备注")
        try await BatchTests.wait(desk)
        try expect(desk.history.count==1,"过期记录不可写")
        desk.updateImported(stage[0],text:nil)
        try await BatchTests.wait(desk)
        try expect(desk.error==nil && desk.history.count==2,desk.error ?? "删除高亮失败")
        desk.saveReviewedPDF()
        try await BatchTests.wait(desk)
        guard let url=desk.result,let pdf=PDFDocument(url:url),let firstPage=pdf.page(at:0)
        else { throw DeskError(desk.error ?? "未生成修订稿") }
        try expect(pdf.pageCount==2 && firstPage.annotations.count==3 &&
                   firstPage.annotations.contains(where:{$0.url?.absoluteString=="https://example.com/"}) &&
                   firstPage.annotations.contains(where:{$0.contents=="隐藏内容" && !$0.shouldDisplay}),"链接和隐藏批注应保留")
        try expect(try Excerpt.read(Sheet(source:url)).map(\.comment)==["更新\n第二行 🖇"],"删除指定批注")
        desk.undo()
        try expect(try Excerpt.read(desk.pages[0]).map(\.comment)==stage.map(\.comment),"撤销删除")
        desk.undo()
        try expect(desk.pages.map(\.id)==original.map(\.id),"撤销修改")
        desk.redo()
        try expect(desk.pages[0].id==result.id && (try Data(contentsOf:input))==source,"重做和原件保护")
        try cases(f,original)
        try Data("changed".utf8).write(to:input,options:.atomic)
        desk.updateImported(stage[0],text:nil)
        try await BatchTests.wait(desk)
        try expect(desk.error != nil && desk.history.count==1 && desk.pages[0].id==result.id,"拒绝已改变的原始来源")
        print("OK  revisit an existing note, delete a highlight, keep hidden notes, links and remaining pages, stale action and undo")
    }

    static func cases(_ f:TestFiles,_ original:[Sheet]) throws {
        var rotated=original[0]
        rotated.crop=CGRect(x:0.01,y:0.02,width:0.8,height:0.87)
        rotated.rotateClockwise()
        rotated.notes=[PageNote(kind:.underline,box:CGRect(x:0.2,y:0.2,width:0.12,height:0.08))]
        guard let target=try Excerpt.read(rotated).first(where:{$0.title=="高亮"})?.target else { throw DeskError("缺少高亮") }
        let copy=rotated.duplicate()
        let changed=try target.apply(to:[rotated,copy,original[1]],at:0,text:"",file:f("new.pdf"))
        try expect(try Excerpt.read(changed[0]).contains { $0.title=="高亮" && $0.comment.isEmpty } &&
                   changed[0].turns==1 && changed[0].crop==rotated.crop && changed[0].notes==rotated.notes,"清空备注保留高亮及裁剪标注")
        try expect(try changed[1].source==copy.source && changed[1].id==copy.id &&
                   Excerpt.read(changed[1]).contains { $0.comment=="=2+2" },"复制页应独立")
        try reject("旋转前后必须重新选取目标") { _=try target.apply(to:original,at:0,text:"a",file:f("wrong.pdf")) }
        try reject("不能把空字符写到修订计划") { _=try target.apply(to:[rotated],at:0,text:"\0",file:f("null.pdf")) }

        let variants=["popup","reply","same","locked","shared","signed","certified","rich"]
        for variant in variants {
            let file=f(variant+".pdf")
            let shared=variant=="shared"
            let secondary=["popup","reply","same"].contains(variant)
            var note="/Type /Annot /Subtype /Text /Rect [120 180 144 204] /Contents (Note)"
            if variant=="popup" { note += " /Popup 5 0 R" }
            if variant=="rich" { note += " /RC (Rich)" }
            if variant=="locked" { note += " /F 132" }
            let catalog=variant=="signed" ? "/AcroForm << /Fields [<< /FT /Sig /V << /Type /Sig >> >>] >>" :
                (variant=="certified" ? "/Perms << /DocMDP << /Type /Sig >> >>" : "")
            let second=variant=="popup" ? "/Subtype /Popup /Parent 4 0 R /Rect [150 100 300 204]" :
                (variant=="reply" ? "/Subtype /Text /Rect [120 80 144 104] /Contents (Reply) /IRT 4 0 R" : note)
            let p="/Type /Page /Parent 2 0 R /MediaBox [0 0 360 500] /Annots [4 0 R \(secondary ? "5 0 R" : "")]"
            try FormTests.writePDF([
                "<< /Type /Catalog /Pages 2 0 R \(catalog) >>",
                "<< /Type /Pages /Kids [3 0 R \(shared ? "6 0 R" : "")] /Count \(shared ? 2 : 1) >>",
                "<< \(p) >>","<< \(note) >>","<< \(second) >>","<< \(p) >>"
            ],to:file)
            let page=Sheet(source:file)
            guard let found=try Excerpt.read(page).first(where:{$0.comment=="Note"}) else { throw DeskError("无法读取 \(variant)") }
            if variant=="locked" { try expect(found.target==nil,"锁定批注没有操作入口"); continue }
            guard let selected=found.target else { throw DeskError("无法选取 \(variant)") }
            let output=f(variant+"-reviewed.pdf")
            if ["popup","rich"].contains(variant) {
                let next=try selected.apply(to:[page],at:0,text:variant=="rich" ? "新的纯文本" : nil,file:output)
                if variant=="popup" {
                    try expect(try PDFEngine.openPDF(next[0].source).page(at:0)?.annotations.isEmpty==true,"移除关联的弹窗")
                } else {
                    try expect(try Excerpt.read(next[0]).first?.comment=="新的纯文本","替换富文本内容")
                }
            } else {
                for update in ["change",nil] {
                    try reject("禁止修改 \(variant)") { _=try selected.apply(to:[page],at:0,text:update,file:output) }
                    try expect(!FileManager.default.fileExists(atPath:output.path),"失败不产出文件 \(variant)")
                }
            }
        }
    }
}
