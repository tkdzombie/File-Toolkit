import Foundation

enum PageSelectionTests {
    static func run() throws {
        for n in 1...60 {
            let hint=PageSelection.example(n)
            let parts=PageSelection.splitExample(n)
            try expect(try !PageSelection.parse(hint,count:n).isEmpty,"选页示例始终可用")
            try expect(try !OfficeAssembly.Division.ranges(parts).groups(n).isEmpty,"拆分示例始终可用")
        }
        try expect(try OfficeAssembly.Division.ranges("４＋１—２，３").groups(4)==[[3,0,1],[2]],"中文加号连接不连续页面")
        try expect(try OfficeAssembly.Division.every(5).groups(2)==[[0,1]],"短文件自动按剩余数量分组")
        do {
            _=try OfficeAssembly.Division.ranges("1-3,2+4").groups(4)
            throw DeskError("未拦截重复")
        } catch { try expect(error.localizedDescription.contains("第 2 页"),"准确指明重复页") }
        try reject("组内重叠") { _=try OfficeAssembly.Division.ranges("1-3+2").groups(4) }
        try reject("缺少加号后的编号") { _=try OfficeAssembly.Division.ranges("1+,2").groups(4) }
        let text = "１６，５－９、  ２—６，\n10–17,4,1"
        let expected = [15,4,5,6,7,8,1,2,3,9,10,11,12,13,14,16,0]
        try expect(try PageSelection.parse(text,count:17) == expected,"全角输入、跨行、交叉区间应按首次出现顺序输出")
        for bad in ["1-6,7","1-6,0","1-6,7-1","1-6,","1-6,   ","1-6,,1","1-6,1.0","1-6,＋2","1-6,一","1-,3"] {
            try reject("即使页码已经选全也要继续校验 \(bad)") { _ = try PageSelection.parse(bad,count:6) }
        }
        try reject("过长的粘贴文本") { _ = try PageSelection.parse(String(repeating:"1,",count:50_000) + "1",count:1) }
        var seed:UInt64 = 90
        func next(_ bound:Int) -> Int {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1
            return Int((seed >> 32) % UInt64(bound))
        }
        for n in 1...180 {
            var ranges = [String]()
            var ordered = [Int]()
            var used = Set<Int>()
            for _ in 0..<(1+next(90)) {
                let start = next(n)+1
                let end = start+next(n-start+1)
                ranges.append(start == end ? "\(start)" : "\(start)-\(end)")
                for i in start...end where used.insert(i).inserted { ordered.append(i-1) }
            }
            let actual = try PageSelection.parse(ranges.joined(separator:","),count:n)
            try expect(actual == ordered,"区间合并与逐页对照不一致 \(n)")
        }
        let input = (1...4000).map { "\($0)-\(99_999-$0)" }.joined(separator:",")
        let start = Date()
        let result = try PageSelection.parse(input,count:100_000)
        let seconds = Date().timeIntervalSince(start)
        try expect(result == Array(0..<99_998),"大量重叠范围应按顺序去重")
        print("OK  fullwidth page numbers, malformed tails, 180 randomized sequences, 4000 overlaps in \(String(format:"%.4f",seconds))s")
    }
}
