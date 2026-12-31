import Foundation
import zlib

/// Read ordinary single-volume Office ZIP packages without extracting a path.
/// Keep the original headers, entry order, comments and compressed streams
/// unless a replacement is explicitly requested and saves space.
/// Layout: https://pkware.cachefly.net/webdocs/casestudies/APPNOTE.TXT §4.3
final class OPCArchive {
    private struct Part {
        let name:String
        let offset:Int
        let method:Int
        let checksum:Int
        let size:Int
        let count:Int
        var header:Data
        let local:Data
        let descriptor:Data
        var start:Int { offset+local.count }
        var end:Int { start+size+descriptor.count }
    }
    private let source:URL
    private let revision:FileStamp
    private let input:FileHandle
    private let parts:[Part]
    private let directory:[String:Int]
    private let trailer:Data
    var names:[String] { parts.map(\.name) }
    func bytes(_ name:String) -> Int? { directory[name].map { parts[$0].count } }
    func storedBytes(_ name:String) -> Int? { directory[name].map { parts[$0].size } }

    private static func unsupported() -> DeskError {
        DeskError("Office 文件已加密、损坏或使用不支持的压缩格式。")
    }
    private static func check(_ valid:Bool) throws {
        if !valid { throw unsupported() }
    }
    private static func data(_ input:FileHandle,_ offset:Int,_ length:Int) throws -> Data {
        try check(offset>=0 && length>=0 && length<=128*1024*1024)
        try input.seek(toOffset:UInt64(offset))
        if length==0 { return Data() }
        var result=Data()
        while result.count<length {
            try Task.checkCancellation()
            guard let next=try input.read(upToCount:length-result.count),!next.isEmpty else { throw unsupported() }
            if result.isEmpty { result=next } else { result.append(next) }
        }
        return result
    }
    init(_ file:URL) throws {
        let cap=128*1024*1024
        guard let stamp=try FileStamp(file),stamp.regular,stamp.size>=22 else { throw Self.unsupported() }
        guard stamp.size<=1_000_000_000 else { throw DeskError("请选择小于 1 GB 的 Office 文件。") }
        source=file
        revision=stamp
        let handle=try FileHandle(forReadingFrom:file)
        input=handle
        let length=Int(stamp.size)
        let tailStart=max(0,length-65557)
        let tail=try Self.data(handle,tailStart,length-tailStart)
        var end:Int?
        for pos in stride(from:tail.count-22,through:0,by:-1) where tail[pos]==0x50 {
            if tail.ft32(pos)==0x06054b50,pos+22+tail.ft16(pos+20)==tail.count { end=pos; break }
        }
        guard let end else { throw Self.unsupported() }
        trailer=tail.subdata(in:end..<tail.count)
        let entries=tail.ft16(end+10)
        let centralSize=tail.ft32(end+12)
        let centralStart=tail.ft32(end+16)
        try Self.check(tail.ft32(end+4)==0 && tail.ft16(end+8)==entries && entries>0 &&
                       entries<=50_000 && centralSize<=32*1024*1024 && centralStart+centralSize==tailStart+end)
        let central=try Self.data(handle,centralStart,centralSize)
        var pos=0,index=[String:Int](),all=[Part](),canonical=Set<String>(),total=0,overhead=0
        for i in 0..<entries {
            try Task.checkCancellation()
            try Self.check(pos+46<=central.count && central.ft32(pos)==0x02014b50 && central.ft16(pos+34)==0)
            let flags=central.ft16(pos+8),method=central.ft16(pos+10)
            let checksum=central.ft32(pos+16),size=central.ft32(pos+20),count=central.ft32(pos+24)
            let nameSize=central.ft16(pos+28),extra=central.ft16(pos+30),comment=central.ft16(pos+32)
            let offset=central.ft32(pos+42),unixKind=(central.ft32(pos+38)>>16)&0xf000
            let next=pos+46+nameSize+extra+comment
            try Self.check(next<=central.count && nameSize>0 && nameSize<=4096 &&
                           (flags & ~0x080e)==0 && (method==8 || (method==0 && size==count)) &&
                           (unixKind==0 || unixKind==0x4000 || unixKind==0x8000) &&
                           offset+30<=centralStart)
            total+=count
            guard size<=cap,count<=cap,total<=2_000_000_000 else { throw DeskError("文档中的内容过大，请先分成较小的文件。") }
            let rawName=central.subdata(in:pos+46..<pos+46+nameSize)
            guard let name=String(data:rawName,encoding:.utf8),let decoded=name.removingPercentEncoding else { throw Self.unsupported() }
            let key=decoded.lowercased()
            let pieces=key.split(separator:"/",omittingEmptySubsequences:false)
            try Self.check(!key.isEmpty && !key.hasPrefix("/") && !key.contains("//") && !key.contains("\\") &&
                           !key.contains(":") && !pieces.contains("..") && !pieces.contains(".") &&
                           key.rangeOfCharacter(from:.controlCharacters)==nil && canonical.insert(key).inserted)
            let fixed=try Self.data(handle,offset,30)
            let suffixLength=fixed.ft16(28)
            let localSize=30+nameSize+suffixLength
            overhead+=localSize
            try Self.check(overhead<=48*1024*1024 && fixed.ft32(0)==0x04034b50 && fixed.ft16(6)==flags &&
                           fixed.ft16(8)==method && fixed.ft16(26)==nameSize && offset+localSize+size<=centralStart)
            let local=fixed + (try Self.data(handle,offset+30,nameSize+suffixLength))
            try Self.check(local.subdata(in:30..<30+nameSize)==rawName)
            let descriptor:Data
            if flags & 8 == 0 {
                try Self.check(local.ft32(14)==checksum && local.ft32(18)==size && local.ft32(22)==count)
                descriptor=Data()
            } else {
                let start=offset+localSize+size
                try Self.check(start+12<=centralStart)
                let candidate=try Self.data(handle,start,min(16,centralStart-start))
                let skip=candidate.ft32(0)==0x08074b50 && candidate.ft32(4)==checksum ? 4 : 0
                try Self.check(candidate.count>=skip+12 && candidate.ft32(skip)==checksum &&
                               candidate.ft32(skip+4)==size && candidate.ft32(skip+8)==count)
                descriptor=candidate.subdata(in:0..<skip+12)
                for (position,value) in [(14,checksum),(18,size),(22,count)] {
                    try Self.check(local.ft32(position)==0 || local.ft32(position)==value)
                }
            }
            all.append(Part(name:name,offset:offset,method:method,checksum:checksum,size:size,count:count,
                            header:central.subdata(in:pos..<next),local:local,descriptor:descriptor))
            index[name]=i
            pos=next
        }
        try Self.check(pos==central.count)
        var expected=0
        for part in all.sorted(by:{$0.offset<$1.offset}) {
            try Self.check(part.offset==expected)
            expected=part.end
        }
        try Self.check(expected==centralStart)
        parts=all
        directory=index
        try validate()
    }

    private func validate() throws {
        guard try revision.sameContents(as:FileStamp(source)) else { throw DeskError("操作过程中原件已更改，请重新导入。") }
    }

    private static func decoded(_ data:Data,part:Part) throws -> Data {
        let plain=part.method==0 ? data : try ZIPCodec.decode(data,expected:part.count)
        try check(plain.count==part.count && ZIPCodec.checksum(plain)==part.checksum)
        return plain
    }
    func read(_ name:String) throws -> Data {
        try validate()
        guard let i=directory[name] else { throw Self.unsupported() }
        let part=parts[i]
        let plain=try Self.decoded(Self.data(input,part.start,part.size),part:part)
        try validate()
        return plain
    }

    /// Supply a replacement only for data that really needs to change. Do not
    /// reuse an older result if the source changed during the operation.
    func rewrite(to file:URL,transform:(String,Data)throws->Data?) throws -> Int {
        try validate()
        try Data().write(to:file,options:.withoutOverwriting)
        var complete=false
        defer { if !complete { try? FileManager.default.removeItem(at:file) } }
        let output=try FileHandle(forWritingTo:file)
        var headers=parts.map(\.header),offset=0,changed=0
        for i in parts.indices.sorted(by:{parts[$0].offset<parts[$1].offset}) {
            try Task.checkCancellation()
            try autoreleasepool {
                let part=parts[i]
                var local=part.local,descriptor=part.descriptor
                var raw=try Self.data(input,part.start,part.size)
                let plain=try Self.decoded(raw,part:part)
                headers[i].ftSet(offset,at:42)
                if let replacement=try transform(part.name,plain),replacement.count<part.count {
                    let packed=part.method==0 ? replacement : try ZIPCodec.encode(replacement)
                    if packed.count<raw.count {
                        let sum=ZIPCodec.checksum(replacement)
                        for (delta,value) in [(0,sum),(4,packed.count),(8,replacement.count)] {
                            headers[i].ftSet(value,at:16+delta)
                            if descriptor.isEmpty || local.ft32(14+delta) != 0 { local.ftSet(value,at:14+delta) }
                            if !descriptor.isEmpty { descriptor.ftSet(value,at:descriptor.count-12+delta) }
                        }
                        raw=packed
                        changed+=1
                    }
                }
                try output.write(contentsOf:local)
                try output.write(contentsOf:raw)
                try output.write(contentsOf:descriptor)
                offset+=local.count+raw.count+descriptor.count
            }
        }
        var end=trailer
        end.ftSet(offset,at:16)
        for header in headers { try output.write(contentsOf:header) }
        try output.write(contentsOf:end)
        try output.close()
        try Task.checkCancellation()
        try validate()
        complete=true
        return changed
    }
}

// All offsets are checked against a complete header or descriptor first.
extension Data {
    func ft16(_ pos:Int) -> Int { Int(self[pos]) | (Int(self[pos+1])<<8) }
    func ft32(_ pos:Int) -> Int { ft16(pos) | (ft16(pos+2)<<16) }
    fileprivate mutating func ftSet(_ value:Int,at pos:Int) {
        for i in 0..<4 { self[pos+i]=UInt8(truncatingIfNeeded:value>>(8*i)) }
    }
}
