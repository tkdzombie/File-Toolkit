import Foundation

enum RowFlowTests {
    @MainActor static func run() async throws {
        let f=try TestFiles(),desk=Desk()
        defer { desk.reset();f.clean() }
        let a=try RowStackTests.csv(f,"一月","单号,部门,数量\nA1,华北,5\nA2,华东,30")
        let b=f("二月.tsv")
        try Data("部门\t数量\t单号\n华东\t12\tA3\n西南\t2\tA4".utf8).write(to:b)
        let c=try RowStackTests.csv(f,"客户","编号,客户\nA1,小在\nA2,乙方")
        let x=f("带公式.xlsx")
        try RowBookTests.sample(x)
        let tool=Tool.sheetRows
        try expect(ToolGroup.office.items.contains(tool) && !tool.pdfOutput && tool.readsOfficeDirectly &&
                   Tool.shouldRun(tool,files:[a,b]) && !Tool.shouldRun(tool,files:[a]),"直接拖入规则")
        for key in ["按列拆分","VLOOKUP","表格核对","Excel汇总","数据匹配","分类分发"] {
            try expect(Tool.search(key).first==tool,"搜索 \(key)")
        }
        desk.load([a,b],as:tool,direct:true)
        try await BatchTests.wait(desk)
        guard let file=desk.result else { throw DeskError(desk.error ?? "未生成汇总") }
        try expect(desk.quickResult && file.lastPathComponent=="一月-汇总.xlsx" &&
                   desk.pages.map(\.source)==[a,b] && desk.pages.allSatisfy(\.isOfficePlaceholder) &&
                   desk.rowWork?.report?.count==4 && desk.followups.contains(.officeAssembly) &&
                   desk.followups.contains(.sheetRows),"拖放直出，不启动排版引擎")
        desk.adjustResult()
        desk.changeRows { $0.options.mode = .split }
        try expect(desk.result==nil && (try? desk.job())==nil,"设置改变后不能导出过期结果")
        await desk.prepareRows()
        try expect(desk.rowWork?.plan.options.key=="部门" && desk.rowWork?.report?.sheets.count==3,"智能拆分列")
        desk.separateRows(true)
        let task=try desk.job()
        try expect(task.producesFolder && task.suffix=="xlsx","分发为独立文件")
        var order=[String]()
        let folder=try task.execute(to:f.root,ordered:{ order=$0 }) { _,_ in }
        let paths=order.map { folder.appendingPathComponent($0) }
        try expect(folder.hasDirectoryPath && order.count==3 && paths[0].lastPathComponent.contains("华北"),"分发目录与次序")
        try expect(try RowBook.read(paths).grids.map(\.name)==["华北","华东","西南"],"每个分发文件只有本组")
        let copy=try task.execute(to:f.root) { _,_ in }
        try expect(copy != folder && FileManager.default.fileExists(atPath:paths[1].path),"重复导出不覆盖")
        desk.changeRows { $0.picks[1].included=false }
        await desk.prepareRows()
        desk.load([c])
        try await BatchTests.wait(desk)
        try expect(desk.rowWork?.plan.picks.map(\.included)==[true,false,true] &&
                   desk.rowWork?.plan.options.mode == .split,"添加工作表保留已有选择")
        desk.changeRows { $0.options.mode = .match }
        await desk.prepareRows()
        try expect(desk.rowWork?.report?.matched==2 && desk.rowWork?.plan.options.otherKey=="编号","自动推荐主键")
        let view=desk.rowWork?.identity
        desk.moveRows(from:2,to:0)
        await desk.prepareRows()
        try expect(desk.rowWork?.plan.picks.first?.id==2 && desk.rowWork?.report?.matched==2,"可靠交换两表方向")
        let named=try desk.job()
        try expect(named.name(named.pages,number:0)=="客户-匹配.xlsx","命名应跟随当前主表")
        desk.undo()
        try expect(view != nil && view==desk.rowWork?.identity,"只改顺序或范围时撤销不丢失源表预览")
        await desk.prepareRows()
        try expect(desk.rowWork?.plan.picks.first?.id==0 && desk.rowWork?.plan.picks[1].included==false,"撤销后恢复设置")
        let stale=try desk.job()
        try Data("编号,客户\nA1,已改".utf8).write(to:c,options:.atomic)
        try reject("过期预览不应保存") { _=try stale.execute(to:f("过期.xlsx")) { _,_ in } }
        try expect(try FileStamp(f("过期.xlsx"))==nil,"不留残件")
        desk.reset()
        desk.load([x],as:tool,direct:true)
        try await BatchTests.wait(desk)
        try expect(!desk.quickResult && desk.rowWork?.issue?.contains("F5")==true && desk.error==nil,"缺少公式结果就提示具体格")
        desk.changeRows { $0.picks[0].range="A2:F3" }
        await desk.prepareRows()
        try expect(desk.rowWork?.report?.formulas==1 && (try? desk.job())==nil,"有缓存值也需明确确认")
        desk.allowRowValues(true)
        let safe=try desk.job().execute(to:f("固定.xlsx")) { _,_ in }
        try expect(try RowBook.read([safe]).grids[0].lines.count==2,"确认后可以导出")
        desk.changeRows { $0.picks[0].range="A2:E5" }
        await desk.prepareRows()
        try expect(desk.rowWork?.plan.values==false && desk.rowWork?.report?.formulas==0,"范围改变后不沿用确认")
        desk.options.range="1"
        await desk.prepareRows()
        try expect(desk.rowsIssue != nil && (try? desk.job())==nil,"选页时不能恢复未选页面数据")
        desk.reset()
        desk.load([a,c],as:tool,direct:true)
        try await BatchTests.wait(desk)
        try expect(!desk.quickResult && desk.rowWork?.issue != nil && desk.error==nil,"列不一致先确认")
        desk.changeTool(.word)
        try await BatchTests.wait(desk)
        try expect(desk.tool == .word && desk.pages.allSatisfy(\.isPDF) && desk.rowWork==nil,"换工具时按需生成 CSV 预览")
        desk.changeTool(tool)
        await desk.prepareRows()
        desk.changeRows { $0.options.widen=true }
        await desk.prepareRows()
        try expect(desk.rowWork?.report?.count==3 && (try? desk.job()) != nil,"已排版的表格仍使用原数据")
        desk.checkpoint()
        desk.pages[0].turns=1
        await desk.prepareRows()
        try expect((try? desk.job())==nil,"有页面修改时不忽略用户编辑")
        desk.reset()
        let old=try RowStackTests.csv(f,"旧","订单号,货号,数量\n0001,甲,1\n0001,乙,2")
        let fresh=try RowStackTests.csv(f,"新","商品,单号,数量\n乙,0001,9\n甲,0001,1")
        let empty=f("空.xlsx")
        try RowBookTests.sample(empty,properties:#"<sheetFormatPr defaultRowHeight="15" zeroHeight="1"/>"#)
        desk.load([old,empty,fresh],as:tool)
        try await BatchTests.wait(desk)
        desk.setPicks(.none)
        desk.setPicks(.all)
        desk.changeRows { $0.options.mode = .compare }
        await desk.prepareRows()
        try expect(desk.rowWork?.plan.enabled.map(\.id)==[0,2] && desk.rowWork?.report==nil,"全选自动排除空白工作表")
        desk.appendRowCriterion()
        try expect(desk.rowWork?.plan.options.criteria.count==1,"匹配列可追加")
        desk.changeRows {
            $0.options.criteria[0] = .init(left:"货号",right:"商品")
            $0.options.compact=true
        }
        await desk.prepareRows()
        try expect(desk.rowWork?.report?.sheets.first?.rows.first?.map(\.raw)==["变化","0001","乙","数量","2","9"],
                   "多列比较只列出改变的单元格")
        desk.swapRowSides()
        await desk.prepareRows()
        try expect(desk.rowWork?.plan.options.leftKeys==["单号","商品"] &&
                   desk.rowWork?.report?.sheets.first?.rows.first?.suffix(2).map(\.raw)==["9","2"],
                   "交换主表同步调换每一列对应关系")
        print("OK  table drops, lazy layout, switching tools, preview invalidation, dispatch, no overwrite, stale input and undo")
    }
}
