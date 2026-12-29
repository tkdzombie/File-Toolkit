import AppKit
enum CatalogTests {
    @MainActor static func run() throws {
        let catalog = Set(ToolGroup.allCases.flatMap { $0.items })
        try expect(catalog == Set(Tool.allCases), "每个工具都要有入口 \(Set(Tool.allCases).subtracting(catalog))")
        try expect(ToolGroup.common.items.count == 14, "常用区控制在两行")
        for mode in Tool.allCases {
            try expect(!mode.detail.isEmpty && !mode.title.isEmpty && NSImage(systemSymbolName: mode.symbol, accessibilityDescription: nil) != nil,
                       "工具图标不存在 \(mode.title) / \(mode.symbol)")
            try expect(Tool.search(mode.title).first == mode, "准确搜索 \(mode.title)")
        }
        for (query, expected) in [("jpg转PDF", Tool.photo), ("PDF 转 Word", .docx), ("加密", .protect), ("OCR", .text), ("合并", .organize), ("shuī yìn", .mark), ("截图转文字", .text)] {
            try expect(Tool.search(query).first == expected, "搜索“\(query)”")
        }
        let picks = ToolGroup.common.items(pinned: [.protect, .clean, .protect])
        for (query, expected) in [("Word→PDF", Tool.word), ("PDF to Excel", .xlsx), ("PDF -> Word", .docx),
                                  ("SVG 转换为 JPEG", .raster), ("ＰＤＦ 转成 文字", .text), ("合同对比", .compare),
                                  ("压缩到指定大小", .compress), ("文件太大", .compress), ("扫描件转Word", .docx),
                                  ("去掉空白页", .organize), ("图片转表格", .xlsx), ("PPTX转PDF", .word)] {
            try expect(Tool.search(query).first == expected, "按表达习惯搜索“\(query)”")
        }
        try expect(Array(picks.prefix(2)) == [.protect, .clean] && picks.count == 14 && Set(picks).count == 14, "常用置顶去重")
        try expect(!Tool.protect.canRunDirectly && !Tool.mark.canRunDirectly, "需要参数应预览")
        print("OK  complete tool catalog, native symbols, aliases, Pinyin and pinned tools")
    }
}
