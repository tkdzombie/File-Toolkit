import Foundation
import zlib

/// ZIP wraps raw DEFLATE and carries its own CRC. Never grow the output
/// beyond the size verified in the central directory.
enum ZIPCodec {
    private static var failed:DeskError { DeskError("Office 内部压缩数据不完整。") }
    static func checksum(_ data:Data) -> Int {
        data.withUnsafeBytes { Int(crc32(0,$0.bindMemory(to:UInt8.self).baseAddress,uInt(data.count))) }
    }

    static func decode(_ data:Data,expected:Int) throws -> Data {
        guard expected>=0,expected<=128*1024*1024,!data.isEmpty,data.count<=128*1024*1024 else { throw failed }
        var stream=z_stream()
        guard inflateInit2_(&stream,-MAX_WBITS,ZLIB_VERSION,Int32(MemoryLayout<z_stream>.size))==Z_OK else { throw failed }
        defer { inflateEnd(&stream) }
        var output=Data(count:expected+1)
        let code=data.withUnsafeBytes { source in
            output.withUnsafeMutableBytes { result in
                stream.next_in=UnsafeMutablePointer(mutating:source.bindMemory(to:UInt8.self).baseAddress)
                stream.next_out=result.bindMemory(to:UInt8.self).baseAddress
                stream.avail_in=uInt(source.count)
                stream.avail_out=uInt(result.count)
                return inflate(&stream,Z_FINISH)
            }
        }
        guard code==Z_STREAM_END,stream.total_out==expected,stream.avail_in==0 else { throw failed }
        output.removeLast()
        return output
    }

    static func encode(_ data:Data) throws -> Data {
        guard data.count<=128*1024*1024 else { throw failed }
        var stream=z_stream()
        guard deflateInit2_(&stream,Z_DEFAULT_COMPRESSION,Z_DEFLATED,-MAX_WBITS,8,Z_DEFAULT_STRATEGY,
                            ZLIB_VERSION,Int32(MemoryLayout<z_stream>.size))==Z_OK else { throw failed }
        defer { deflateEnd(&stream) }
        var output=Data(count:Int(deflateBound(&stream,uLong(data.count))))
        let code=data.withUnsafeBytes { source in
            output.withUnsafeMutableBytes { result in
                stream.next_in=UnsafeMutablePointer(mutating:source.bindMemory(to:UInt8.self).baseAddress)
                stream.next_out=result.bindMemory(to:UInt8.self).baseAddress
                stream.avail_in=uInt(source.count)
                stream.avail_out=uInt(result.count)
                return deflate(&stream,Z_FINISH)
            }
        }
        guard code==Z_STREAM_END,stream.avail_in==0 else { throw failed }
        output.count=Int(stream.total_out)
        return output
    }
}
