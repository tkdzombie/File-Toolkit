import Foundation

/// Edit the Office package itself. No copy of the original document is
/// embedded in an output, and no intermediate PDF is used for reconstruction.
enum OfficeAssembly {
    enum Division:Equatable {
        case headings(Int),sections,breaks
    }

    private static func inputs(_ files:[URL],target:URL) throws -> [FileStamp] {
        guard !files.isEmpty,files.count<=100,try FileStamp(target)==nil else {
            throw DeskError("请选择 1 到 100 份原件和新的输出位置。")
        }
        let format=files[0].pathExtension.lowercased()
        guard files.allSatisfy({ $0.pathExtension.lowercased()==format }),format=="docx" else {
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

    static func merge(_ files:[URL],to target:URL) throws {
        try Task.checkCancellation()
        let stamps=try inputs(files,target:target)
        guard files.count>=2,files[0].pathExtension.lowercased()==target.pathExtension.lowercased() else {
            throw DeskError("请选择两份或更多同类原件。")
        }
        let fm=FileManager.default
        let dir=try fm.url(for:.itemReplacementDirectory,in:.userDomainMask,appropriateFor:target,create:true)
        defer { try? fm.removeItem(at:dir) }
        let stage=dir.appendingPathComponent("merged."+target.pathExtension.lowercased())
        let composer=WordAssembly()
        for (i,file) in files.enumerated() {
            try Task.checkCancellation()
            let doc=try WordParts(file)
            try composer.append(doc.all,source:doc,final:i==files.count-1)
        }
        try composer.save(to:stage)
        try verify(files,stamps)
        try Task.checkCancellation()
        try fm.moveItem(at:stage,to:target)
    }

    static func split(_ file:URL,by division:Division,into folder:URL) throws -> [URL] {
        try Task.checkCancellation()
        let stamps=try inputs([file],target:folder)
        let fm=FileManager.default
        let dir=try fm.url(for:.itemReplacementDirectory,in:.userDomainMask,appropriateFor:folder,create:true)
        defer { try? fm.removeItem(at:dir) }
        let stage=dir.appendingPathComponent("parts",isDirectory:true)
        try fm.createDirectory(at:stage,withIntermediateDirectories:false)
        let doc=try WordParts(file)
        let pieces=try doc.divided(by:division)
        guard pieces.count>=2,pieces.count<=500 else { throw DeskError("找不到足够的分隔位置，或拆分份数超过 500。") }
        var results=[URL]()
        for (i,piece) in pieces.enumerated() {
            try Task.checkCancellation()
            try autoreleasepool {
                let label=piece.title.isEmpty ? file.deletingPathExtension().lastPathComponent : piece.title
                let name=String(format:"%03ld-",i+1)+safeName(label)+".docx"
                let target=stage.appendingPathComponent(name)
                let composer=WordAssembly()
                try composer.append(piece,source:doc,final:true)
                try composer.save(to:target)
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
