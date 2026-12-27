import Foundation

struct AssemblyOptions:Equatable {
    enum Action { case automatic,merge,split }
    enum WordRule:String,CaseIterable {
        case automatic="自动识别",headings="按标题",sections="按分节符",breaks="按手动分页符"
    }
    var action=Action.automatic
    var word=WordRule.automatic
    var level=1
    var step=1
    var custom=false
    var ranges=""
    var freeze=false

    func splits(_ count:Int) -> Bool { action == .split || action == .automatic && count==1 }
    func rule(_ kind:String) -> OfficeAssembly.Division {
        if kind != "docx" { return custom ? .ranges(ranges):.every(step) }
        switch word {
        case .automatic: return .automatic
        case .headings: return .headings(level)
        case .sections: return .sections
        case .breaks: return .breaks
        }
    }
    var layout:Self { var value=self; value.freeze=false; return value }
}

struct AssemblyInfo {
    struct Part:Equatable,Identifiable {
        let id:Int
        let source:URL
        let index:Int
        let title:String
        let name:String
    }
    let files:[URL]
    let details:[URL:String]
    let shortest:Int?
    let layout:AssemblyOptions
    let parts:[Part]
    let checks:[Int:BookCheck]
    var selected:Set<Int>
    private let input:InputSnapshot

    static func makePart(_ file:URL,title:String,position:Int,index:Int,many:Bool) -> Part {
        let stem=file.deletingPathExtension().lastPathComponent
        let label=title.isEmpty ? stem:title
        let prefix=many && !title.isEmpty ? String(stem.prefix(22))+"-":""
        let name=String(format:"%03ld-",position+1)+OfficeAssembly.safeName(prefix+label)+"."+file.pathExtension.lowercased()
        return Part(id:position,source:file,index:index,title:label,name:name)
    }

    init(_ job:ExportJob) throws {
        input=try InputSnapshot(job.pages)
        let files=try job.assemblySources(allowSingle:true)
        self.files=files
        let layout=job.options.assembly.layout
        self.layout=layout
        let kind=job.suffix
        var names=[Part](),details=[URL:String](),checks=[Int:BookCheck](),counts=[Int]()
        for file in files {
            try Task.checkCancellation()
            try autoreleasepool {
                if job.splitsOffice {
                    let plan:OfficeAssembly.Plan
                    do { plan=try OfficeAssembly.plan(file,by:layout.rule(kind)) }
                    catch let error as DeskError where files.count>1 {
                        throw DeskError(file.lastPathComponent+"\n"+error.localizedDescription)
                    }
                    if let count=plan.count { counts.append(count) }
                    guard plan.labels.count+names.count<=1000 else { throw DeskError("每批最多拆成 1,000 份。") }
                    for (i,label) in plan.labels.enumerated() {
                        if let inspect=plan.inspect { checks[names.count]=try inspect(i) }
                        names.append(Self.makePart(file,title:label,position:names.count,index:i,many:files.count>1))
                    }
                    details[file]="\(plan.labels.count) 份"
                } else {
                    switch kind {
                    case "docx":
                        let doc=try WordParts(file)
                        details[file]="\(doc.root.descendants("w:sectPr").count) 节"
                    case "pptx":
                        let doc=try SlideParts(file)
                        counts.append(doc.slides.count)
                        details[file]="\(doc.slides.count) 页"
                    case "xlsx":
                        let doc=try BookParts(file)
                        counts.append(doc.visible.count)
                        let hidden=doc.tabs.count-doc.visible.count
                        details[file]=hidden==0 ? "\(doc.tabs.count) 张表":"\(doc.tabs.count) 张表 · 隐藏 \(hidden)"
                    default: break
                    }
                }
            }
        }
        try input.validate()
        self.details=details
        shortest=counts.min()
        self.checks=checks
        parts=names
        selected=Set(names.indices)
    }

    var valueCount:Int { checks.reduce(0) { $0+(selected.contains($1.key) ? $1.value.values:0) } }
    var firstBlocked:Int? { checks.keys.filter { selected.contains($0) && checks[$0]?.blocked==true }.min() }
    func unavailable(freeze:Bool) -> Set<Int> {
        Set(checks.keys.filter { selected.contains($0) && (!freeze || checks[$0]?.blocked==true) })
    }
    func issue(freeze:Bool) -> String? {
        if let id=firstBlocked,let c=checks[id] { return c.message }
        if !freeze,valueCount>0 { return "\(valueCount) 处公式引用了分开的表。请调整范围或勾选「跨表公式转为值」。" }
        return nil
    }

    mutating func restore(from prior:Self) {
        var rule=layout,oldRule=prior.layout
        rule.action = .split
        oldRule.action = .split
        guard !parts.isEmpty,rule==oldRule else { return }
        let ignored=Dictionary(grouping:prior.parts.filter { !prior.selected.contains($0.id) },by:\.source)
            .mapValues { Set($0.map(\.index)) }
        for part in parts where ignored[part.source]?.contains(part.index)==true { selected.remove(part.id) }
    }

    enum Choice { case all,none,invert }
    mutating func choose(_ choice:Choice) {
        switch choice {
        case .all: selected=Set(parts.indices)
        case .none: selected=[]
        case .invert: selected.formSymmetricDifference(parts.indices)
        }
    }
    func save(_ job:ExportJob,into dir:URL,progress:(Int,Int)->Void) throws -> [String] {
        let changed=DeskError("拆分列表已经变化，请检查后重试。")
        guard try files==job.assemblySources(),job.options.assembly.layout==layout,!selected.isEmpty else { throw changed }
        try input.validate()
        var names=[String](),offset=0
        for file in files {
            try Task.checkCancellation()
            try autoreleasepool {
                let plan=try OfficeAssembly.plan(file,by:layout.rule(job.suffix),freeze:job.options.assembly.freeze)
                for (i,label) in plan.labels.enumerated() {
                    try Task.checkCancellation()
                    let expected=Self.makePart(file,title:label,position:offset,index:i,many:files.count>1)
                    guard parts.indices.contains(offset),parts[offset]==expected else { throw changed }
                    if selected.contains(offset) {
                        try autoreleasepool {
                            progress(names.count+1,selected.count)
                            try plan.write(i,dir.appendingPathComponent(expected.name))
                            names.append(expected.name)
                        }
                    }
                    offset+=1
                }
            }
        }
        guard offset==parts.count,names.count==selected.count else { throw changed }
        try input.validate()
        return names
    }
}

extension ExportJob {
    var splitsOffice:Bool { tool == .officeAssembly && options.assembly.splits(bySource.count) }
    func assemblySources(allowSingle:Bool=false) throws -> [URL] {
        let sets=bySource
        let files=sets.compactMap { $0.first.map(original) }
        guard !files.isEmpty,files.count<=100,Set(files).count==files.count else {
            throw DeskError("请选择 1 到 100 份不同的原件。")
        }
        try OfficeAssembly.validateTypes(files)
        guard options.range.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,
              sets.flatMap({ $0.map(\.id) })==pages.map(\.id),sets.allSatisfy({ nativeOffice($0) != nil }) else {
            throw DeskError("拆合需要完整原件。请清除选页并撤销页面修改，或在「合并整理」中另存 PDF。")
        }
        guard allowSingle || splitsOffice || files.count>=2 else { throw DeskError("再拖入一份同类文件即可合并。") }
        return files
    }
}

extension OfficeAssembly {
    static func validateTypes(_ files:[URL]) throws {
        let types=Set(files.map { $0.pathExtension.lowercased() })
        guard let ext=types.first,types.count==1,OfficeParts.extensions.contains(ext) else {
            throw DeskError("每次只拆合一种格式，请分别拖入 DOCX、XLSX 或 PPTX。混合文件可用「合并整理」输出 PDF。")
        }
    }
}
