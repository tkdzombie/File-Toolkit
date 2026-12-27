import Foundation

/// Streaming writer for new Office packages. Never extract a path from a
/// document to the file system. The local and central ZIP records use the
/// same byte counts, CRC and fixed timestamp, independent of the machine.
final class OPCOutput {
    typealias Reader=() throws -> Data
    private var names=Set<String>()
    private var entries=[(name:String,read:Reader)]()
    private var staging:URL?
    private var xmlBytes=0
    private let manifest=PartXML("Types",["xmlns":OfficeWriter.base+"/package/2006/content-types"],[
        PartXML("Default",["Extension":"rels","ContentType":"application/vnd.openxmlformats-package.relationships+xml"]),
        PartXML("Default",["Extension":"xml","ContentType":"application/xml"])
    ])

    func add(_ name:String,type:String,read:@escaping Reader) throws {
        let parts=name.split(separator:"/",omittingEmptySubsequences:false)
        guard !name.isEmpty,name.utf8.count<=1024,!name.contains(".."),!parts.contains(""),!parts.contains("."),
              name.utf8.allSatisfy({ (65...90).contains($0) || (97...122).contains($0) ||
                  (48...57).contains($0) || [45,46,47,95].contains($0) }),
              name.hasSuffix(".rels") || !type.isEmpty,type.utf8.count<=1024,
              entries.count<49_999,names.insert(name.lowercased()).inserted else {
            throw DeskError("文档部件的名称无效、重复或数量过多。")
        }
        if !name.hasSuffix(".rels") {
            manifest.children.append(PartXML("Override",["PartName":"/"+name,"ContentType":type]))
        }
        entries.append((name,read))
    }
    func add(_ name:String,type:String,xml:PartXML) throws {
        // Freeze one part at a time. Large decks and worksheets should
        // not keep all parsed element trees alive until ZIP finalization.
        try add(name,type:type,xmlBytes:xml.data())
    }
    func add(_ name:String,type:String,xmlBytes bytes:Data) throws {
        xmlBytes+=bytes.count
        guard xmlBytes<=1_000_000_000 else { throw DeskError("Office 文档的文本内容过大，请分组处理。") }
        if xmlBytes<=24*1024*1024 {
            try add(name,type:type) { bytes }
        } else {
            let fm=FileManager.default
            let dir=staging ?? fm.temporaryDirectory.appendingPathComponent("FileToolkit-"+UUID().uuidString,isDirectory:true)
            if staging==nil {
                try fm.createDirectory(at:dir,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
                staging=dir
            }
            let file=dir.appendingPathComponent(String(entries.count))
            try bytes.write(to:file,options:.withoutOverwriting)
            try add(name,type:type) { try Data(contentsOf:file) }
        }
    }
    deinit { if let staging { try? FileManager.default.removeItem(at:staging) } }
    func relate(_ source:String,_ links:[OfficeLink]) throws {
        guard !links.isEmpty else { return }
        guard Set(links.map(\.id)).count==links.count else { throw DeskError("文档部件引用编号重复。") }
        let rels=PartXML("Relationships",["xmlns":OfficeWriter.base+"/package/2006/relationships"],links.map(\.xml))
        try add(OfficeLink.relationships(source),type:"",xml:rels)
    }

    func write(to output:URL) throws {
        try Task.checkCancellation()
        guard output.isFileURL,try FileStamp(output)==nil else { throw DeskError("保存位置已存在文件，请换一个名称。") }
        let fm=FileManager.default
        let dir=try fm.url(for:.itemReplacementDirectory,in:.userDomainMask,appropriateFor:output,create:true)
        defer { try? fm.removeItem(at:dir) }
        let scratch=dir.appendingPathComponent("new."+output.pathExtension.lowercased())
        try Data().write(to:scratch,options:.withoutOverwriting)
        let writer=try FileHandle(forWritingTo:scratch)
        var index=Data(),offset=0,total=0
        func store(_ name:String,data:Data) throws {
            try Task.checkCancellation()
            let key=Data(name.utf8)
            let count=data.count
            total+=count
            guard total<=2_000_000_000,count<=128*1024*1024 else { throw DeskError("合并结果太大，请分批处理。") }
            let compressed=count<96 ? data : try ZIPCodec.encode(data)
            let useDeflate=compressed.count<count
            let bytes=useDeflate ? compressed : data
            let crc=ZIPCodec.checksum(data)
            var info=Data()
            for n in [20,0x800,useDeflate ? 8 : 0,0,33] { info.opc16(n) }
            for n in [crc,bytes.count,count] { info.opc32(n) }
            info.opc16(key.count)
            info.opc16(0)
            var header=Data()
            header.opc32(0x04034b50)
            header.append(info)
            header.append(key)
            index.opc32(0x02014b50)
            index.opc16(20)
            index.append(info)
            index.append(Data(repeating:0,count:10))
            index.opc32(offset)
            index.append(key)
            offset+=header.count+bytes.count
            guard offset+index.count+22<=1_000_000_000,index.count<=32*1024*1024 else {
                throw DeskError("输出文件大于 1 GB，请分批保存。")
            }
            try writer.write(contentsOf:header)
            try writer.write(contentsOf:bytes)
        }
        try store("[Content_Types].xml",data:manifest.data())
        for entry in entries {
            try Task.checkCancellation()
            try autoreleasepool { try store(entry.name,data:entry.read()) }
        }
        var trailer=Data()
        trailer.opc32(0x06054b50)
        trailer.opc32(0)
        trailer.opc16(entries.count+1)
        trailer.opc16(entries.count+1)
        trailer.opc32(index.count)
        trailer.opc32(offset)
        trailer.opc16(0)
        try writer.write(contentsOf:index)
        try writer.write(contentsOf:trailer)
        try writer.close()
        let verified=try OfficeParts(scratch)
        guard verified.package.names.count==entries.count+1 else { throw DeskError("输出 Office 文件不完整。") }
        for name in verified.package.names {
            try Task.checkCancellation()
            try autoreleasepool { _=try verified.package.read(name) }
        }
        try Task.checkCancellation()
        try fm.moveItem(at:scratch,to:output)
    }
}

private extension Data {
    mutating func opc16(_ n:Int) {
        append(UInt8(truncatingIfNeeded:n))
        append(UInt8(truncatingIfNeeded:n>>8))
    }
    mutating func opc32(_ n:Int) { opc16(n); opc16(n>>16) }
}
