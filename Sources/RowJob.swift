import Foundation

extension Imported {
    static func rowOriginals(_ files:[URL]) throws -> Self {
        var data=Self()
        for file in files where data.originals[file]==nil {
            try Task.checkCancellation()
            guard RowBook.types.contains(file.pathExtension.lowercased()),
                  let stamp=try FileStamp(file),stamp.regular else {
                throw DeskError("请选择本机的 XLSX、CSV 或 TSV 文件。")
            }
            data.originals[file]=file
            var sheet=Sheet(source:file)
            sheet.revision=stamp
            sheet.sourcePageCount=1
            data.pages.append(sheet)
        }
        return data
    }
}

extension ExportJob {
    var separateRows:Bool { tool == .sheetRows && rowExport?.separate==true }

    func rowFiles() throws -> [URL] {
        let groups=bySource
        let files=groups.compactMap { $0.first.map(original) }
        guard tool == .sheetRows,!files.isEmpty,Set(files).count==files.count,
              files.allSatisfy({ RowBook.types.contains($0.pathExtension.lowercased()) }) else {
            throw DeskError("请拖入 XLSX、CSV 或 TSV。旧版 Excel 可先用「格式互转」转为 XLSX。")
        }
        guard options.range.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,
              groups.flatMap({ $0.map(\.id) })==pages.map(\.id) else {
            throw DeskError("表格需要完整原件。请清除选页或还原页面顺序。")
        }
        for (batch,url) in zip(groups,files) {
            guard batch.first?.sourcePageCount==batch.count,batch.enumerated().allSatisfy({ i,p in
                (p.source==url || p.convertedFrom?.0==url) && p.index==i && p.turns==0 && !p.hasCrop &&
                    p.parentSource==nil && p.notes.isEmpty && p.correction==nil && p.tableCorrection==nil && !p.chapterEdited
            }) else { throw DeskError("请先撤销页面调整，再按原件汇总。") }
        }
        return files
    }
}

struct RowPlan:Equatable {
    var picks:[RowPick]
    var options=RowOptions()
    var values=false
    var separate=false
    var enabled:[RowPick] { picks.filter(\.included) }
    var divides:Bool { options.mode == .split || options.mode == .stack && options.bySheet }
    var files:Bool { divides && separate }
    var pair:Bool { options.mode.paired }
}

struct RowWorkspace {
    let input:InputSnapshot
    let files:[URL]
    let book:RowBook
    let defaults:[RowPick]
    let columns:[[Int]]
    let orderIDs:[UUID]
    let identity=UUID()
    var plan:RowPlan
    var left=[String]()
    var right=[String]()
    var report:RowReport?
    var issue:String?

    init(_ job:ExportJob,restoring saved:RowPlan?=nil) throws {
        input=try InputSnapshot(job.pages)
        files=try job.rowFiles()
        book=try RowBook.read(files)
        try input.validate()
        let fresh=book.grids.map(RowPick.init)
        columns=try book.grids.map { try Task.checkCancellation();return $0.usedColumns }
        orderIDs=fresh.map { _ in UUID() }
        defaults=fresh
        plan=RowPlan(picks:fresh)
        if var saved,saved.picks.count<=fresh.count,Set(saved.picks.map(\.id))==Set(0..<saved.picks.count) {
            saved.picks.append(contentsOf:fresh.dropFirst(saved.picks.count))
            saved.values=false
            plan=saved
        }
        try calculate()
    }
    var ready:Bool {
        guard let report,report.count>0 else { return false }
        return report.formulas==0 || plan.values
    }
    var primary:URL? {
        guard let pick=plan.picks.first(where:\.included),book.grids.indices.contains(pick.id) else { return nil }
        return book.grids[pick.id].file
    }
    var automatic:Bool {
        guard ready,let report,report.errors==0,!report.skipped,
              plan.options==RowOptions(),plan.picks==defaults,plan.picks.allSatisfy(\.included),
              left.count>=2,files.count>=2,book.grids.count==files.count else { return false }
        return book.grids.allSatisfy { grid in
            guard let row=grid.lines.first,row.number==1 else { return false }
            return row.cells.values.allSatisfy { $0.kind == .text && !$0.cached }
        }
    }

    private static func recommend(_ labels:[String],_ preferences:[String]) -> String {
        let keys=labels.map(RowTable.key)
        for candidate in preferences {
            if let i=keys.firstIndex(of:RowTable.key(candidate)) { return labels[i] }
        }
        return labels.first ?? ""
    }
    static let idNames=["单号","编号","ID","订单号","工号","学号","产品编码","商品编码","货号","序号","姓名","名称"]
    static let groupNames=["部门","区域","地区","组别","分类","类别","分组","省份","城市","门店","负责人","客户","班级"]

    mutating func calculate() throws {
        try Task.checkCancellation()
        report=nil
        issue=nil
        let selected=plan.enabled
        func names(_ position:Int) -> [String] {
            guard selected.indices.contains(position) else { return [] }
            let pick=selected[position]
            guard book.grids.indices.contains(pick.id) else { return [] }
            return (try? RowTable(book.grids[pick.id],pick:pick,skipTitles:false,headerOnly:true).names) ?? []
        }
        left=names(0)
        right=plan.pair ? names(1):[]
        if plan.pair {
            if !left.contains(plan.options.key) {
                let common=Set(right.map(RowTable.key))
                let shared=left.filter { common.contains(RowTable.key($0)) }
                let standard=Self.idNames.map(RowTable.key)
                let key=Self.recommend(left,Self.idNames)
                plan.options.key=standard.contains(RowTable.key(key)) || shared.isEmpty ? key:Self.recommend(shared,Self.idNames)
            }
            if !right.contains(plan.options.otherKey) {
                plan.options.otherKey=Self.recommend(right,[plan.options.key]+Self.idNames)
            }
        } else if plan.options.mode == .split,!left.contains(plan.options.key) {
            plan.options.key=Self.recommend(left,Self.groupNames)
        }
        do {
            report=try RowReport.make(book,selected,plan.options)
        } catch let problem as DeskError { issue=problem.localizedDescription }
        try input.validate()
        try Task.checkCancellation()
    }
}

struct RowExport {
    let primary:URL
    let files:[URL]
    let input:InputSnapshot
    let report:RowReport
    let separate:Bool
    let values:Bool
    let mode:RowOptions.Mode

    init(_ workspace:RowWorkspace) throws {
        if let issue=workspace.issue { throw DeskError(issue) }
        guard let report=workspace.report else { throw DeskError("正在计算表格，请稍候。") }
        guard report.count>0 else { throw DeskError("两张表内容一致。勾选「保留相同项」即可一并导出。") }
        guard workspace.ready else { throw DeskError("请先确认使用已保存的计算结果。") }
        guard let primary=workspace.primary else { throw DeskError("请选择来源表。") }
        self.primary=primary
        files=workspace.files
        input=workspace.input
        self.report=report
        separate=workspace.plan.files
        values=workspace.plan.values
        mode=workspace.plan.options.mode
    }
    func save(_ job:ExportJob,into dir:URL,progress:(Int,Int)->Void) throws -> [String] {
        guard try job.rowFiles()==files else { throw DeskError("来源已变化，请重新预览。") }
        try input.validate()
        var names=[String]()
        if separate {
            for (i,sheet) in report.sheets.enumerated() {
                try Task.checkCancellation()
                progress(i+1,report.sheets.count)
                let name=String(format:"%03ld-",i+1)+OfficeAssembly.safeName(sheet.name)+".xlsx"
                try autoreleasepool { try RowOutput.write(report,to:dir.appendingPathComponent(name),values:values,index:i) }
                names.append(name)
            }
        } else {
            try RowOutput.write(report,to:dir.appendingPathComponent("single.xlsx"),values:values,progress:progress)
            names=["single.xlsx"]
        }
        try Task.checkCancellation()
        try input.validate()
        return names
    }
}
