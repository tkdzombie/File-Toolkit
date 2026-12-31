import Foundation

/// Inspect Word 97-2003 copies before opening them in the desktop application.
/// Read the actual CFB directory, not strings inside text, images or old saves.
/// [MS-CFB] §§2.2–2.4, 2.6; [MS-DOC] FibBase and Macros storage.
enum LegacyWord {
    static func validate(_ input: URL) throws {
        let unsupported = DeskError("无法确认旧版 DOC 的格式，或文档含有宏、嵌入对象或加密内容。请用 Word 另存为无宏 DOCX，或在首页「Word 排版」选择 LibreOffice 预览。")
        guard let stamp = try FileStamp(input), stamp.regular, stamp.size <= 1_000_000_000 else { throw unsupported }
        let data = try Data(contentsOf:input,options:.mappedIfSafe)
        guard data.count >= 512, data.starts(with:[0xd0,0xcf,0x11,0xe0,0xa1,0xb1,0x1a,0xe1]),
              data.ft16(28) == 0xfffe, data.ft32(56) == 4096 else { throw unsupported }
        let size: Int
        switch (data.ft16(26),data.ft16(30)) {
        case (3,9): size = 512
        case (4,12): size = 4096
        default: throw unsupported
        }
        guard data.count % size == 0 else { throw unsupported }
        let sectors = data.count / size - 1, perFAT = size / 4
        func offset(_ sector: Int) throws -> Int {
            guard sector < sectors else { throw unsupported }
            return (sector + 1) * size
        }

        // The header points to the first 109 FAT sectors. Large illustrated
        // documents can require additional lists of pointers (DIFAT).
        let count = data.ft32(44), end = 0xfffffffe
        guard count > 0, count <= min(sectors, 32_768) else { throw unsupported }
        var fat = [Int](), next = data.ft32(68), seen = Set<Int>()
        for i in 0..<min(count,109) { fat.append(try offset(data.ft32(76 + 4*i))) }
        while fat.count < count {
            try Task.checkCancellation()
            guard seen.insert(next).inserted else { throw unsupported }
            let block = try offset(next)
            for i in 0..<min(count-fat.count,perFAT-1) {
                fat.append(try offset(data.ft32(block + 4*i)))
            }
            next = data.ft32(block + size - 4)
        }

        // Unknown storages (including Macros and ObjectPool) require review.
        // Embedded pictures live in ordinary Data streams.
        let streams: Set<String> = ["0Table","1Table","Data","WordDocument","Item","Properties",
            "\u{1}CompObj","\u{1}Ole","\u{5}SummaryInformation","\u{5}DocumentSummaryInformation"]
        var word: Int?, tables = Set<String>()
        var directory = data.ft32(48)
        while directory != end {
            try Task.checkCancellation()
            let first = directory == data.ft32(48)
            guard seen.count < 16_384, seen.insert(directory).inserted, directory / perFAT < fat.count else {
                throw unsupported
            }
            let block = try offset(directory)
            for pos in stride(from:block,to:block+size,by:128) {
                let kind = data[pos+66], length = data.ft16(pos+64)
                let root = first && pos == block
                if kind == 0 && !root { continue }
                guard (4...64).contains(length), length % 2 == 0, data.ft16(pos+length-2) == 0,
                      let name = String(data:data[pos..<(pos+length-2)],encoding:.utf16LittleEndian) else {
                    throw unsupported
                }
                if root {
                    guard kind == 5, name == "Root Entry" else { throw unsupported }
                } else if kind == 1 {
                    guard name == "MsoDataStore" || name.range(of:#"^cxds[0-9]+$"#,options:.regularExpression) != nil
                    else { throw unsupported }
                } else {
                    guard kind == 2, streams.contains(name) else { throw unsupported }
                    if name == "WordDocument" {
                        guard word == nil, data.ft32(pos+120) >= 4096 else { throw unsupported }
                        word = try offset(data.ft32(pos+116))
                    } else if name == "1Table" || name == "0Table" { tables.insert(name) }
                }
            }
            directory = data.ft32(fat[directory / perFAT] + 4 * (directory % perFAT))
        }
        guard let word, data.ft16(word) == 0xa5ec, data.ft16(word+2) >= 0xc1 else { throw unsupported }
        let flags = data.ft16(word+10)
        // Reject templates, encryption and obfuscation. Check the selected table.
        guard flags & 0x8101 == 0, tables.contains(flags & 0x0200 == 0 ? "0Table" : "1Table") else {
            throw unsupported
        }
    }
}
