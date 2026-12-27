import AppKit

enum ReviewIndexTests {
    @MainActor static func run() async throws {
        let f=try TestFiles()
        let desk=Desk()
        defer { f.clean(); desk.cleanup() }
        let reader=try ExcerptTests.annotated(f)
        let blank=try f.pdf("gap.pdf",pages:90)
        var tail=Sheet(source:blank,index:89)
        let cover=PageNote(kind:.cover,box:Sheet.full)
        tail.notes=[.init(kind:.strike,box:.init(x:0.2,y:0.5,width:0.25,height:0.1),comment:"三月 · Monthly"),
                    .init(kind:.highlight,box:.init(x:0.2,y:0.2,width:0.25,height:0.1))]
        var hidden=tail.duplicate()
        hidden.notes.append(cover)
        var crop=tail.duplicate()
        crop.crop=CGRect(x:0.2,y:0.26,width:0.25,height:0.29)
        let pages=try PDFEngine.load(reader)+PDFEngine.load(blank)+[hidden,crop,tail]
        desk.pages=pages
        desk.tool = .highlights
        desk.select(0)
        desk.options.range="2,4"
        let list=try ReviewIndex(pages)
        desk.reviewIndex=list
        let all=list.matching(.all)
        try expect(all.count==4 && all.map(\.row)==[0,0,94,94],"跨文档筛出四处可见批注")
        try expect(all.map(\.entry.title)==["高亮","便笺","高亮","删除线"],"以页面和可见位置排序")
        try expect(all.allSatisfy{$0.entry.quote.isEmpty},"索引不逐页渲染或提取文字层")
        try expect(list.matching(.noted).count==3 && list.matching(.marked).count==3,"按备注或标注筛选")
        try expect(list.matching(.noted,query:"  monTHLy ").first?.entry.id==all.last?.entry.id &&
                   list.matching(.noted,query:"隐藏").isEmpty,"只搜索可见备注")
        desk.focusReview(all[1])
        desk.stepReview(1)
        try expect(desk.index==94 && desk.excerptFocus?.id==all[2].id && desk.options.range=="2,4","跳过无标注页且选页范围保留")
        desk.stepReview(-1)
        try expect(desk.index==0 && desk.excerptFocus?.id==all[1].id,"反向跨页")
        desk.select(44)
        desk.stepReview(-1)
        try expect(desk.excerptFocus?.id==all[1].id,"从空白页向前")
        desk.select(23)
        desk.stepReview(1)
        try expect(desk.excerptFocus?.id==all[2].id,"从空白页向后")
        desk.options.excerpts.filter = .noted
        desk.stepReview(1)
        try expect(desk.excerptFocus?.id==all[3].id,"跳过不匹配的标注")
        desk.stepReview(1)
        try expect(desk.excerptFocus?.id==all[0].id,"循环到首条")
        desk.stepReview(-1)
        try expect(desk.excerptFocus?.id==all[3].id,"循环到末条")
        desk.options.excerpts.filter = .all
        let p=CGPoint(x:0.26,y:0.25)
        desk.pickReview(at:p,tolerance:.zero)
        try expect(desk.excerptFocus?.id==all[2].id,"在预览中点选高亮")
        desk.pickReview(at:.init(x:0.26,y:0.49),tolerance:CGSize(width:0.01,height:0.02))
        try expect(desk.excerptFocus?.id==all[3].id,"较小的批注可以用显示点数容差命中")
        desk.pages[94].rotateClockwise()
        try expect(desk.reviewIndex==nil && desk.excerptFocus==nil,"改变可见区域后清除索引")
        desk.focusReview(all[1])
        try expect(desk.index==94 && desk.excerptFocus==nil,"拒绝过期索引")
        print("OK  jump through two PDFs, filtered comments, click small highlights, retain page range and expire stale entries")
    }
}
