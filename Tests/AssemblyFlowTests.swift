import AppKit

enum AssemblyFlowTests {
    @MainActor static func run() async throws {
        let f=try TestFiles(),desk=Desk()
        defer { desk.reset(); f.clean() }
        let (a,b)=try AssemblyTests.sample(f.root)
        let books=try BookAssemblyTests.originals(f.root)
        let input=try [b,a].map { try Data(contentsOf:$0) }
        let tool=Tool.officeAssembly
        try expect(ToolGroup.office.items.contains(tool) && !tool.pdfOutput &&
                   !Tool.shouldRun(tool,files:[a]) && Tool.shouldRun(tool,files:[b,a]) &&
                   Tool.resolved(nil,files:[a,b]) == .word,"单份拖入先查看拆分，多份拖入合并，首页仍默认转 PDF")
        for query in ["合并Word","文档合并","拆分Excel","PPT拆分","合并表格","docx拆分"] {
            try expect(Tool.search(query).first==tool,"搜索 \(query)")
        }
        desk.load([b,a],as:tool,direct:true)
        try await BatchTests.wait(desk)
        guard let output=desk.result else { throw DeskError(desk.error ?? "未直接生成合并件") }
        try expect(desk.quickResult && !output.hasDirectoryPath && output.lastPathComponent=="B-合并.docx" &&
                   desk.pages.map(\.source)==[b,a],"拖入免排版，按拖放顺序命名")
        let joined=try WordParts(output)
        try expect(joined.root.descendants("w:t").map(\.text).first=="Beta","合并结果顺序正确")
        try expect(desk.followups.contains(tool),"可从合并结果直接拆分")
        desk.adjustResult()
        await desk.prepareAssembly()
        try expect(!desk.home && desk.assemblyInfo?.files.count==2,"调整时免排版")
        await desk.proofAssembly()
        guard let proof=desk.assemblyProof else { throw DeskError(desk.error ?? "没有合并预览") }
        try expect(proof.pages.count==2 && desk.pages.allSatisfy(\.isOfficePlaceholder) && !desk.canReceive,
                   "实际合并稿可按需预览，工作区仍用原件")
        desk.assemblyProof=nil
        desk.reorderOffice(from:0,to:1)
        try expect(desk.pages.map(\.source)==[a,b] && desk.result==nil,"直接重排整份原件")
        desk.undo()
        try expect(desk.pages.map(\.source)==[b,a],"支持撤销")
        desk.redo()
        try expect(desk.pages.map(\.source)==[a,b],"支持重做")
        desk.options.range="1"
        try reject("存在选页时不可擅自还原原件") { _=try desk.job() }
        desk.options.range=""
        desk.changeTool(.extract)
        try expect(desk.busy==nil && desk.pages.allSatisfy(\.isOfficePlaceholder),"拆合和提图之间免排版")
        desk.changeTool(tool)
        desk.changeTool(.crop)
        try await BatchTests.wait(desk)
        try expect(desk.tool == .crop && desk.pages.allSatisfy(\.isPDF),"切换到页面工具才排版")
        desk.undo()
        try expect(desk.pages.allSatisfy(\.isPDF),"撤销不会带回原件占位")
        desk.changeTool(tool)
        desk.pages[0].turns=1
        try reject("原件不能覆盖用户旋转") { _=try desk.job() }
        desk.reset()
        desk.load([output],as:tool,direct:true)
        try await BatchTests.wait(desk)
        try expect(!desk.home && desk.tool==tool && desk.pages.map(\.source)==[output],"单份拖入等待勾选拆分结果")
        try reject("未看到输出列表不可盲目导出") { _=try desk.job() }
        await desk.prepareAssembly()
        guard let preview=desk.assemblyInfo else { throw DeskError(desk.assemblyIssue ?? "无法预览拆分") }
        try expect(preview.parts.map(\.title)==["Beta","Alpha"],"自动识别标题优先")
        desk.chooseAssembly(.none)
        try reject("全部取消后不输出空目录") { _=try desk.job() }
        desk.toggleAssembly(1)
        await desk.proofAssembly(0)
        try expect(desk.assemblyProof?.pages.count==1 && desk.assemblyInfo?.selected==[1],
                   "可以检查未选中的拆分稿且不影响勾选状态")
        desk.assemblyProof=nil
        desk.quickSave()
        try await BatchTests.wait(desk)
        guard let receipt=desk.receipt,let part=receipt.files.first else { throw DeskError(desk.error ?? "缺少拆分结果") }
        try expect(try receipt.files.count==1 && receipt.target.hasDirectoryPath &&
                   part.lastPathComponent=="002-Alpha.docx" && WordParts(part).root.descendants("w:t").first?.text=="Alpha",
                   "只输出所选章，序号保持与预览一致")
        try expect(desk.followups.contains(tool),"可从拆分结果整理后再合并")
        desk.options.assembly.word = .sections
        try expect(desk.assemblyInfo==nil && desk.result==nil,"变更规则不能误用旧结果")
        desk.load([books[0]])
        try await BatchTests.wait(desk)
        try expect(desk.error != nil && desk.pages.map(\.source)==[output],"混合格式拒绝整批且不丢失当前选择")
        desk.error=nil
        desk.reset()
        desk.load(books,as:tool)
        try await BatchTests.wait(desk)
        desk.options.assembly.action = .split
        desk.options.assembly.freeze=true
        await desk.prepareAssembly()
        try expect(desk.assemblyInfo?.parts.count==4,"预览多工作簿按表拆分")
        desk.quickSave()
        try await BatchTests.wait(desk)
        try expect(desk.receipt?.files.count==4 && desk.receipt?.files.last?.lastPathComponent.contains("second")==true,
                   desk.error ?? "多份工作簿可在同一文件夹输出")
        desk.continueWith(.officeAssembly)
        try await BatchTests.wait(desk)
        try expect(desk.sourceCount==4 && !desk.home && !desk.splittingOffice && desk.result==nil,
                   "拆分后续接合并，先调整顺序，不自动合并回去")
        try expect(try [b,a].map { try Data(contentsOf:$0) }==input,"应用操作不改变原件")
        desk.reset()
        desk.load([output],as:tool)
        try await BatchTests.wait(desk)
        await desk.prepareAssembly()
        let stale=try desk.job()
        try Data("changed".utf8).write(to:output,options:.atomic)
        try reject("原件已更新，过期预览不能保存") { _=try stale.execute(to:f.root){_,_ in} }
        print("OK  one-drop Office assembly, editable order, selected chapters, batch splits, stale guard and tool switching")
    }
}
