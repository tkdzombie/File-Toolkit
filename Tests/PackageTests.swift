import Foundation

enum PackageTests {
    static func run() throws {
        let f=try TestFiles()
        defer { f.clean() }
        let input=f("压缩内容.docx")
        let body=String(repeating:"原文 <w:t>合同附件</w:t> ",count:510)
        let large=Data((0..<280_000).map { UInt8(truncatingIfNeeded:($0*19)^($0>>5)) })
        let path="word/media/image1.png"
        try OfficeWriter.package(input,main:"word/document.xml") { package in
            try package.xml("word/document.xml",body)
            try large.write(to:package.file(path))
            try Data().write(to:package.file("word/empty.xml"))
        }
        let zip=try OPCArchive(input)
        let original=try Data(contentsOf:input)
        try expect(zip.names.count==5 && zip.names.contains("[Content_Types].xml"),"应列出五个成员")
        try expect(try zip.read(path)==large && zip.read("word/empty.xml").isEmpty,"读压缩、未压缩和空内容")
        try reject("拒绝不存在的条目") { _=try zip.read("word/no.xml") }
        let output=f("压缩结果.docx")
        let count=try zip.rewrite(to:output) { name,_ in name==path ? Data("缩略内容".utf8) : nil }
        let changed=try OPCArchive(output)
        try expect(count==1 && changed.names==zip.names,"原顺序和文件名应保留")
        for name in zip.names {
            try expect(try changed.read(name)==(name==path ? Data("缩略内容".utf8) : zip.read(name)),"只替换媒体文件 \(name)")
        }
        let same=f("较大的替换.docx")
        try expect(try zip.rewrite(to:same) { name,_ in name==path ? large+large : nil }==0 &&
                   Data(contentsOf:same)==original && Data(contentsOf:input)==original,"变大时保留原有压缩流，原件不受影响")
        try reject("已有文件不可覆盖") { _=try zip.rewrite(to:output){ _,_ in nil } }
        try reject("输入不可被当作输出") { _=try zip.rewrite(to:input){ _,_ in nil } }
        try expect(try Data(contentsOf:input)==original,"源文件保持不变")
        try expect(try officePart(output,path)=="缩略内容","系统解压工具回读改写成员")
        let empty=try ZIPCodec.encode(Data())
        try expect(try ZIPCodec.decode(empty,expected:0).isEmpty,"空的 DEFLATE 流")
        try reject("不要接受过量输出或尾随内容") { _=try ZIPCodec.decode(empty+Data([0]),expected:0) }
        try reject("尺寸不符的 DEFLATE") { _=try ZIPCodec.decode(ZIPCodec.encode(large),expected:1) }
        try malformed(original,files:f)
        let stale=f("过期.docx")
        try original.write(to:stale)
        let previous=try OPCArchive(stale)
        try Data("不同".utf8).write(to:stale,options:.atomic)
        try reject("源文件失效不应输出") { _=try previous.rewrite(to:f("过期输出.docx")){_,_ in nil} }
        try expect(!FileManager.default.fileExists(atPath:f("过期输出.docx").path),"保留工作目录整洁")
        if WordConverter.hasOffice {
            let input=f("原件.rtf"),file=f("串流.docx"),output=f("串流-改写.docx")
            try TextFormats.write([[[String(repeating:"原文",count:500)]]],as:.rtf,to:input)
            try WordConverter.convert([.init(source:input,target:file)],format:.docx)
            let source=try OPCArchive(file)
            let content=try source.read("word/document.xml")
            let replacement=Data("<w:document xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\"><w:body/></w:document>".utf8)
            try expect(content.count>replacement.count,"原始串流应长于替换内容")
            let count=try source.rewrite(to:output) { name,_ in name=="word/document.xml" ? replacement : nil }
            try expect(try count==1 && OPCArchive(output).read("word/document.xml")==replacement &&
                       officePart(output,"word/document.xml")==String(decoding:replacement,as:UTF8.self),"数据描述符回读")
        }
        print("OK  Open XML package, empty and compressed entries, selective rewrite, larger replacement and collision protection")
    }
    static func malformed(_ data:Data,files f:TestFiles) throws {
        let path=f("异常.docx"),output=f("失败.docx")
        func fails(_ contents:Data,_ title:String) throws {
            try contents.write(to:path,options:.atomic)
            try reject(title) {
                let package=try OPCArchive(path)
                _=try package.rewrite(to:output){ _,_ in nil }
            }
            try expect(!FileManager.default.fileExists(atPath:output.path),"异常输入遗留输出文件")
        }
        for n in [0,1,21,22,30,data.count-1,data.count-17] { try fails(Data(data.prefix(n)),"拒绝截断文件") }
        let label=Data("word/media/image1.png".utf8)
        guard let a=data.range(of:label),let b=data.range(of:label,options:.backwards),a != b else { throw DeskError("测试部件缺失") }
        func both(_ replacement:String) -> Data {
            var copy=data
            copy.replaceSubrange(b,with:replacement.utf8)
            copy.replaceSubrange(a,with:replacement.utf8)
            return copy
        }
        try fails(both("word/../example01.png"),"上级目录路径")
        try fails(both("word\\media\\image1.png"),"反斜杠")
        try fails(both("WORD/MEDIA/IMAGE1.PNG").dropLast(),"文件尾缺失")
        for location in [a.upperBound,a.lowerBound-22,a.lowerBound-16,a.lowerBound-12,b.lowerBound-26,b.lowerBound-4] {
            var copy=data
            copy[location] ^= 1
            try fails(copy,"校验值、大小、标志、数据或位置错误 \(location)")
        }
        var directory=data
        directory[b.lowerBound-46+41]=0xa1
        try fails(directory,"不接收符号链接")
        var unsafe=data
        unsafe[a.lowerBound-30+6] |= 1
        unsafe[b.lowerBound-46+8] |= 1
        try fails(unsafe,"拒绝加密的压缩流")
        print("OK  truncation, invalid member names, invalid sizes, checksum mismatch, links and encrypted entries fail without output")
    }
}
