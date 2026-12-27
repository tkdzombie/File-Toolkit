import Foundation

enum BookReviewTests {
    @MainActor static func run() async throws {
        let f=try TestFiles(),desk=Desk()
        defer { desk.reset(); f.clean() }
        let books=try BookAssemblyTests.originals(f.root)
        let blank=f("无缓存.xlsx")
        try BookAssemblyTests.sample(blank,key:"039",color:"FF2175BD",amount:19,omitCache:true)
        desk.load([books[0],blank],as:.officeAssembly)
        try await BatchTests.wait(desk)
        desk.options.assembly.action = .split
        await desk.prepareAssembly()
        guard let info=desk.assemblyInfo else { throw DeskError(desk.assemblyIssue ?? "未读取拆分结果") }
        try expect(info.parts.count==4 && info.checks.count==2 && info.valueCount==1,"只提示确实需要转换或不能拆分的汇总")
        try expect(info.checks[1]?.message.contains("B1")==true && info.checks[3]?.message.contains("计算值")==true,
                   "详细说明定位到单元格并指出缺少缓存")
        try reject("保存前拦截无缓存公式") { _=try desk.job() }
        desk.options.assembly.freeze=true
        try reject("开启转值也不能掩盖缺失缓存") { _=try desk.job() }
        desk.omitBlockedParts()
        try expect(try desk.job().assembly?.selected==[0,1,2],"取消异常页可正常继续")
        desk.options.assembly.freeze=false
        try reject("关闭转值恢复提示") { _=try desk.job() }
        desk.omitBlockedParts()
        try expect(try desk.job().assembly?.valueCount==0,"只统计选择的拆分件")
        desk.options.assembly.action = .merge
        await desk.prepareAssembly()
        desk.options.assembly.action = .split
        await desk.prepareAssembly()
        try expect(desk.assemblyInfo?.selected==[0,2],"查看原件再切回，保留勾选")
        desk.options.assembly.custom=true
        desk.options.assembly.ranges="1-2"
        await desk.prepareAssembly()
        try expect(try desk.job().assembly?.checks.isEmpty==true && desk.assemblyInfo?.selected==[0,1],
                   "相关表一起导出可保留公式，不再要求转值")
        desk.quickSave()
        try await BatchTests.wait(desk)
        guard let last=desk.receipt?.files.last else { throw DeskError(desk.error ?? "没有保存结果") }
        let src=try OfficeSource(last)
        try expect(try src.xml("xl/worksheets/sheet2.xml").descendants("f").first?.text=="'收款 明细'!B2",
                   "一起导出保留原公式")
        print("OK  before-save workbook checks, missing values, selection-aware results, regrouping and formula preservation")
    }
}
