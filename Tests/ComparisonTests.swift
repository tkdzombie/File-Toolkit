import AppKit

enum ComparisonTests {
    @MainActor static func run() async throws {
        let f = try TestFiles()
        defer { f.clean() }
        let old = try f.pdf("原件 A.pdf",pages:2)
        let new = try f.pdf("新版 <B>.pdf",pages:2)
        let desk = Desk()
        defer { desk.cleanup() }
        desk.load([old],as:.compare)
        try await BatchTests.wait(desk)
        let single = try desk.job()
        try expect(single.comparisonSides?.left.count == 1 && single.comparisonSides?.right.first?.index == 1,"同一文件选两页")
        desk.load([new])
        try await BatchTests.wait(desk)
        let texts = [
            "总价 👩🏽‍💻\n按件 125.50 元\n本条删除\n保留原文",
            "第二页\n禁止外传<script>demo</script>",
            "总价 👩🏽‍💻\n按件 135.50 元\n保留原文",
            "增加说明\n第二页\n禁止外传<script>demo</script>"
        ]
        for i in 0...3 { desk.pages[i].correction = texts[i] }
        desk.options.grouping = .perPage
        let job = try desk.job()
        try expect(job.groups.count == 1 && job.suffix == "html" && !job.tool.pdfOutput,"比对报告合成一份")
        let comparison = try job.comparison()
        try expect(comparison.rows.filter(\.changed).count == 3,"修改、删除、新增各一行")
        let html = comparison.html(onlyChanges:false)
        try expect(html.contains("1<del>2</del>5.50") && html.contains("1<ins>3</ins>5.50"),"仅标出替换的字符")
        try expect(html.contains("👩🏽‍💻") && html.contains("第 2 页") && html.contains("新版 &lt;B&gt;.pdf"),"保留字形、页码和标题")
        try expect(!html.contains("<script>") && html.contains("&lt;script&gt;") && html.contains("default-src 'none'") && !html.contains(f.root.path),"HTML 文本转义及隐私")
        let save = try job.execute(to:f("changes.html")) { _,_ in }
        try expect(try String(contentsOf:save,encoding:.utf8) == html, "预览与导出一致")
        desk.options.compare.changesOnly = true
        desk.options.compare.reverse = true
        let reversed = try (try desk.job()).comparison().html(onlyChanges:true)
        try expect(reversed.contains("1<ins>2</ins>5.50") && !reversed.contains("禁止外传"),"交换左右，只保留改动")
        desk.options.range = "1,2,3"
        try expect(try desk.job().comparisonSides?.left.count == 1, "交换后按文件分组")
        desk.options.range = "1"
        try reject("比对需要两侧") { _ = try desk.job() }
        desk.options.range = "1,4"
        desk.pages[0].correction = "甲 乙 123"
        desk.pages[3].correction = "甲乙123"
        desk.options.compare.ignoreSpace = true
        let ignored = try (try desk.job()).comparison()
        try expect(!ignored.rows.contains(where:\.changed) && ignored.html(onlyChanges:true).contains("未发现文字差异"),"忽略空格与相同结果")
        desk.options.compare.ignoreSpace = false
        desk.previewComparison()
        try await BatchTests.wait(desk)
        try expect(desk.review?.rows.first?.changed == true && !desk.canReceive,"比对弹窗结果")
        desk.review = nil
        let pages = desk.pages
        desk.pages.append(Sheet(source:try f.pdf("其他.pdf")))
        desk.options.range = ""
        try reject("不能误比三份文件") { _ = try desk.job() }
        desk.pages = pages
        print("OK  comparison input grouping, character precision, reverse, ignore whitespace, markup, view and export")
        for n in 0..<140 {
            let a = (0..<(n*17%40)).map { ($0*$0+n+$0*5)%11 }
            let b = (0..<(n*11%36)).map { ($0*7+n*11)%11 }
            let matches = try SequenceAlignment.pairs(a,b)
            var i = -1, j = -1
            for (x,y) in matches {
                try expect(x > i && y > j && a[x] == b[y],"重复行配对异常 \(n)")
                i=x; j=y
            }
            let expected = (a.count+b.count-b.difference(from:a).count)/2
            try expect(matches.count == expected,"短序列应匹配最长公共子序列 \(n)")
        }
        let common = Array(0..<20000)
        let changed = [-1] + common.prefix(11000) + [-2] + common.suffix(9000) + [-3]
        let long = try SequenceAlignment.pairs(common,Array(changed))
        try expect(long.count == 20000, "两万行文档插入三行仍应对齐")
        print("OK  140 differential LCS checks and 20,000-line insertion")
    }
}
