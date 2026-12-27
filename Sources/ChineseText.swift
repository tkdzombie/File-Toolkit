import Foundation

/// Some Quartz fonts share glyphs between radicals and the corresponding Han
/// characters. Each mapped pair occupies one UTF-16 code unit, keeping PDFKit's
/// substring ranges valid even after a lookup is normalized.
enum ChineseText {
    static let characters: [Unicode.Scalar:Unicode.Scalar] = {
        #if TESTING
        let url = URL(fileURLWithPath:FileManager.default.currentDirectoryPath)
            .appendingPathComponent("Resources/Notices/Unicode-Radicals.txt")
        #else
        let url = Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/Notices/Unicode-Radicals.txt")
        #endif
        var result = [Unicode.Scalar:Unicode.Scalar]()
        guard let data = try? String(contentsOf:url,encoding:.utf8) else { return result }
        for line in data.split(whereSeparator:\.isNewline) where line.first != "#" {
            let fields = line.split(separator:";",omittingEmptySubsequences:false)
            guard fields.count == 3,
                  let code = UInt16(fields[1].trimmingCharacters(in:.whitespaces),radix:16),
                  let value = UInt16(fields[2].trimmingCharacters(in:.whitespaces),radix:16),
                  let from = Unicode.Scalar(code), let to = Unicode.Scalar(value) else { continue }
            result[from] = to
        }
        return result
    }()

    static func readable(_ input:String) -> String {
        guard input.unicodeScalars.contains(where:{ (0x2E80...0x2FD5).contains($0.value) }) else { return input }
        var output = String.UnicodeScalarView()
        for s in input.unicodeScalars { output.append(characters[s] ?? s) }
        return String(output)
    }

    /// Apply only to newly typeset Quartz content. Never modify a user's source
    /// PDF or reinterpret an explicit radical in newly typed text.
    static func finish(_ raw:URL,to target:URL,verbatim:Set<Unicode.Scalar> = []) throws {
        let scratch = try Scratch()
        defer { scratch.clean() }
        let path = scratch.url("mapping.txt")
        let map = characters.compactMap { key,value in
            verbatim.contains(key) ? nil : "\(key.value) \(value.value)"
        }.sorted().joined(separator:"\n")
        guard !map.isEmpty else { return try LocalPDF.run([raw.path,target.path]) }
        try map.write(to:path,atomically:true,encoding:.utf8)
        try LocalPDF.run(["unicode",raw.path,path.path,target.path],helper:.composer)
    }
    static func radicals(_ input:String) -> Set<Unicode.Scalar> {
        Set(input.unicodeScalars.filter { (0x2E80...0x2FD5).contains($0.value) })
    }
}
