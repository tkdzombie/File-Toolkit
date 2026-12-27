import Foundation

/// Edit the Office package itself. No copy of the original document is
/// embedded in an output, and no intermediate PDF is used for reconstruction.
enum OfficeAssembly {
    enum Division:Equatable {
        case automatic,headings(Int),sections,breaks
        case every(Int),ranges(String)

        func groups(_ count:Int,sheets:Bool=false) throws -> [[Int]] {
            guard count>0,count<=10_000 else { throw DeskError("请选择包含 1 到 10,000 页或工作表的文档。") }
            let limit=DeskError("请分批拆分，每次最多 500 份。")
            switch self {
            case let .every(n):
                guard n>0 else { throw DeskError(sheets ? "每份至少 1 张表。":"每份至少 1 页。") }
                let step=min(n,count)
                guard (count+step-1)/step<=500 else { throw limit }
                return stride(from:0,to:count,by:step).map { Array($0..<min($0+step,count)) }
            case let .ranges(text):
                guard text.utf8.count<=8000 else { throw limit }
                let size=sheets ? "共 \(count) 张可见工作表":"共 \(count) 页"
                let hint=PageSelection.splitExample(count)
                if text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {
                    throw DeskError("\(size)，请输入拆分范围，如 \(hint)。")
                }
                let fields=text.folding(options:.widthInsensitive,locale:nil).replacingOccurrences(of:"、",with:",")
                    .split(separator:",",omittingEmptySubsequences:false)
                guard fields.count<=500 else { throw limit }
                var used=Set<Int>()
                return try fields.enumerated().map { index,field in
                    var group=[Int]()
                    for part in field.split(separator:"+",omittingEmptySubsequences:false) {
                        guard !part.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,
                              let indices=try? PageSelection.parse(String(part),count:count),!indices.isEmpty else {
                            throw DeskError("\(size)，请检查第 \(index+1) 组。可输入 \(hint)。")
                        }
                        for n in indices {
                            guard used.insert(n).inserted else {
                                let label=sheets ? "第 \(n+1) 张表":"第 \(n+1) 页"
                                throw DeskError("\(label) 重复，请检查第 \(index+1) 组。")
                            }
                            group.append(n)
                        }
                    }
                    return group
                }
            default: throw DeskError("请选择按数量或指定范围拆分。")
            }
        }
    }

    struct Plan {
        let labels:[String]
        var count:Int? = nil
        var inspect:((Int)throws -> BookCheck?)? = nil
        let write:(Int,URL) throws -> Void
    }

    private static func inputs(_ files:[URL],target:URL) throws -> [FileStamp] {
        guard !files.isEmpty,files.count<=100,try FileStamp(target)==nil else {
            throw DeskError("请选择 1 到 100 份原件和新的输出位置。")
        }
        let format=files[0].pathExtension.lowercased()
        guard files.allSatisfy({ $0.pathExtension.lowercased()==format }),OfficeParts.extensions.contains(format) else {
            throw DeskError("请使用同一种格式的 Office 文档。")
        }
        return try files.map {
            guard let item=try FileStamp($0),item.regular else { throw DeskError("原件已移动或无法读取。") }
            return item
        }
    }
    private static func verify(_ files:[URL],_ stamps:[FileStamp]) throws {
        for (file,stamp) in zip(files,stamps) where try !stamp.sameContents(as:FileStamp(file)) {
            throw DeskError("合并或拆分期间原件发生了变化。")
        }
    }

    static func merge(_ files:[URL],to target:URL,progress:(Int,Int)->Void={_,_ in}) throws {
        try Task.checkCancellation()
        let stamps=try inputs(files,target:target)
        guard files.count>=2,files[0].pathExtension.lowercased()==target.pathExtension.lowercased() else {
            throw DeskError("请选择两份或更多同类原件。")
        }
        let fm=FileManager.default
        let dir=try fm.url(for:.itemReplacementDirectory,in:.userDomainMask,appropriateFor:target,create:true)
        defer { try? fm.removeItem(at:dir) }
        let stage=dir.appendingPathComponent("merged."+target.pathExtension.lowercased())
        switch stage.pathExtension {
        case "docx":
            let composer=WordAssembly()
            for (i,file) in files.enumerated() {
                try Task.checkCancellation()
                progress(i+1,files.count)
                let doc=try WordParts(file)
                try composer.append(doc.all,source:doc,final:i==files.count-1)
            }
            try composer.save(to:stage)
        case "pptx":
            let deck=SlideAssembly()
            for (i,file) in files.enumerated() {
                try Task.checkCancellation()
                progress(i+1,files.count)
                let doc=try SlideParts(file)
                try deck.append(doc,indices:Array(doc.slides.indices))
            }
            try deck.save(to:stage)
        case "xlsx":
            let book=BookAssembly()
            for (i,file) in files.enumerated() {
                try Task.checkCancellation()
                progress(i+1,files.count)
                let source=try BookParts(file)
                try book.append(source,indices:Array(source.tabs.indices))
            }
            try book.save(to:stage)
        default: throw DeskError("此类文档暂不支持合并。")
        }
        try verify(files,stamps)
        try Task.checkCancellation()
        try fm.moveItem(at:stage,to:target)
    }

    static func plan(_ file:URL,by division:Division,freeze:Bool=false) throws -> Plan {
        switch file.pathExtension.lowercased() {
        case "docx":
            let doc=try WordParts(file)
            let parts=try doc.divided(by:division == .automatic ? doc.suggested : division)
            return Plan(labels:parts.map(\.title)) { index,target in
                let composer=WordAssembly()
                try composer.append(parts[index],source:doc,final:true)
                try composer.save(to:target)
            }
        case "pptx":
            let doc=try SlideParts(file)
            let groups=try division.groups(doc.slides.count)
            return Plan(labels:try groups.map { try doc.label($0) },count:doc.slides.count) { index,target in
                let composer=SlideAssembly()
                try composer.append(doc,indices:groups[index])
                try composer.save(to:target)
            }
        case "xlsx":
            let doc=try BookParts(file)
            let groups=try doc.groups(division)
            return Plan(labels:groups.map(doc.label),count:doc.visible.count,inspect:{ index in
                try BookCheck.inspect(doc,indices:groups[index])
            }) { index,target in
                let book=BookAssembly()
                try book.append(doc,indices:groups[index],freeze:freeze)
                try book.save(to:target)
            }
        default: throw DeskError("此类文档暂不支持拆分。")
        }
    }

    static func split(_ file:URL,by division:Division,into folder:URL,freeze:Bool=false) throws -> [URL] {
        try Task.checkCancellation()
        let stamps=try inputs([file],target:folder)
        let fm=FileManager.default
        let dir=try fm.url(for:.itemReplacementDirectory,in:.userDomainMask,appropriateFor:folder,create:true)
        defer { try? fm.removeItem(at:dir) }
        let stage=dir.appendingPathComponent("parts",isDirectory:true)
        try fm.createDirectory(at:stage,withIntermediateDirectories:false)
        let parts=try plan(file,by:division,freeze:freeze)
        guard !parts.labels.isEmpty,parts.labels.count<=500 else { throw DeskError("找不到足够的分隔位置，或拆分份数超过 500。") }
        var results=[URL]()
        for (i,text) in parts.labels.enumerated() {
            try Task.checkCancellation()
            try autoreleasepool {
                let label=text.isEmpty ? file.deletingPathExtension().lastPathComponent : text
                let name=String(format:"%03ld-",i+1)+safeName(label)+"."+file.pathExtension.lowercased()
                let target=stage.appendingPathComponent(name)
                try parts.write(i,target)
                results.append(folder.appendingPathComponent(name))
            }
        }
        try verify([file],stamps)
        try Task.checkCancellation()
        try fm.moveItem(at:stage,to:folder)
        return results
    }

    static func safeName(_ label:String) -> String {
        let unsafe=CharacterSet(charactersIn:"/\\:*?\"<>|").union(.controlCharacters)
        let components=label.components(separatedBy:unsafe).filter { !$0.isEmpty }
        var text=""
        for char in components.joined(separator:" ").trimmingCharacters(in:.whitespacesAndNewlines) {
            guard text.utf8.count+char.utf8.count<=165,text.count<66 else { break }
            text.append(char)
        }
        return text.isEmpty ? "文档" : text
    }
}
