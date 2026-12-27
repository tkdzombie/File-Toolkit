import Foundation
import ImageIO
import UniformTypeIdentifiers
import zlib

/// ImageIO can return a fully sized image with the bottom replaced by blank
/// pixels even when both status APIs say "complete". Check the container once
/// on import. Keep memory bounded for large scans and cancellation responsive.
enum ImageIntegrity {
    private struct Broken:Error {}
    static func check(_ url:URL, source:CGImageSource) throws {
        guard let identifier = CGImageSourceGetType(source) as String? else { throw DeskError("不是可用的图片。") }
        let type = UTType(identifier)
        do {
            guard CGImageSourceGetStatus(source) == .statusComplete else { throw Broken() }
            if type == .png || type == .jpeg || type == .webP || type == .bmp {
                let handle = try FileHandle(forReadingFrom:url)
                defer { try? handle.close() }
                let data = Reader(handle)
                switch type {
                case .png: try png(data)
                case .jpeg: try jpeg(data)
                default:
                    let bytes = try FileStamp(url)?.size ?? 0
                    try data.advance(type == .webP ? 4 : 2)
                    let declared = try data.number(4,littleEndian:true)
                    if declared > 0 && declared + (type == .webP ? 8 : 0) > bytes { throw Broken() }
                }
            }
        } catch is Broken {
            throw DeskError("“\(url.lastPathComponent)”内容不完整或损坏，请重新获取原图。")
        }
    }

    private final class Reader {
        let handle:FileHandle
        var buffer = Data()
        var offset = 0
        init(_ handle:FileHandle) { self.handle = handle }
        func fill() throws {
            if offset < buffer.count { return }
            try Task.checkCancellation()
            guard let new = try handle.read(upToCount:131072), !new.isEmpty else { throw Broken() }
            buffer = new
            offset = 0
        }
        func byte() throws -> UInt8 {
            try fill()
            defer { offset += 1 }
            return buffer[offset]
        }
        func number(_ n:Int,littleEndian:Bool = false) throws -> Int {
            var result = 0
            for i in 0..<n {
                let part = try Int(byte())
                if littleEndian { result |= part << (i*8) }
                else { result = (result << 8) | part }
            }
            return result
        }
        func advance(_ n:Int,update:((UnsafePointer<UInt8>,Int)->Void)? = nil) throws {
            var amount = n
            while amount > 0 {
                try fill()
                let available = min(buffer.count-offset,amount)
                if let update {
                    buffer.withUnsafeBytes { (raw:UnsafeRawBufferPointer) in
                        update(raw.baseAddress!.advanced(by:offset).assumingMemoryBound(to:UInt8.self),available)
                    }
                }
                offset += available
                amount -= available
            }
        }
        func nextMarker() throws -> UInt8 {
            while true {
                try fill()
                offset = buffer.withUnsafeBytes { (raw:UnsafeRawBufferPointer) in
                    let start = raw.baseAddress!
                    guard let ff = memchr(start.advanced(by:offset),0xff,buffer.count-offset) else { return buffer.count + 1 }
                    return start.distance(to:UnsafeRawPointer(ff))+1
                }
                if offset > buffer.count { continue }
                var code = try byte()
                while code == 0xff { code = try byte() }
                if code != 0 { return code }
            }
        }
    }

    private static func jpeg(_ data:Reader) throws {
        guard try data.number(2) == 0xffd8 else { throw Broken() }
        var started = false
        while true {
            let code = try data.nextMarker()
            if code == 0xd9 {
                guard started else { throw Broken() }
                return
            }
            if code == 0xd8 { throw Broken() }
            if (0xd0...0xd7).contains(code) || code == 1 { continue }
            if code == 0xda { started = true }
            let length = try data.number(2)
            guard length >= 2 else { throw Broken() }
            try data.advance(length-2)
        }
    }
    private static func png(_ data:Reader) throws {
        guard try data.number(4) == 0x89504e47, try data.number(4) == 0x0d0a1a0a else { throw Broken() }
        var header = false, payload = false
        while true {
            let length = try data.number(4)
            guard length <= 0x7fff_ffff else { throw Broken() }
            var code = 0, check = crc32(0,nil,0)
            try data.advance(4) { ptr,count in
                for j in 0..<count { code = (code << 8) | Int(ptr[j]) }
                check = crc32(check,ptr,uInt(count))
            }
            if !header {
                guard code == 0x49484452, length == 13 else { throw Broken() }
                header = true
            }
            let critical = code & 0x20000000 == 0 || code == 0x74524e53
            try data.advance(length) { ptr,count in
                if critical { check = crc32(check,ptr,uInt(count)) }
            }
            let expected = try data.number(4)
            if critical && Int(check) != expected { throw Broken() }
            if code == 0x49444154 && length > 0 { payload = true }
            if code == 0x49454e44 {
                guard length == 0 && payload else { throw Broken() }
                return
            }
        }
    }
}
