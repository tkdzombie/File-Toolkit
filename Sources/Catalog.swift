import SwiftUI

enum ToolGroup: String, CaseIterable, Identifiable {
    case common = "常用", pdf = "PDF", convert = "转换", office = "Office", image = "图片与识别", review = "审阅"
    var id: Self { self }
    var items: [Tool] {
        switch self {
        case .common: return Tool.grid.flatMap { $0 }
        case .pdf: return [.organize, .edit, .split, .crop, .join, .layout, .slice, .compress, .mark, .searchable, .protect, .extract, .annotate, .redact]
        case .convert: return [.word, .photo, .docx, .xlsx, .pptx, .raster, .longImage, .text, .csv, .markdown, .html, .rtf, .officeFormat, .officeSlim]
        case .office: return [.officeAssembly, .sheetRows, .officeSlim, .officeFormat, .word, .extract, .docx, .xlsx, .pptx, .compare, .visual]
        case .review: return [.edit, .find, .compare, .visual, .form, .annotate, .highlights, .redact, .outline, .mark, .protect, .clean, .searchable]
        case .image: return [.photo, .scan, .resize, .cutout, .cards, .raster, .longImage, .crop, .extract, .text, .searchable, .docx, .xlsx, .codes]
        }
    }
    func items(pinned: [Tool]) -> [Tool] {
        if self != .common { return items }
        var seen = Set<Tool>()
        return Array((pinned + items).filter { seen.insert($0).inserted }.prefix(14))
    }
}

extension Tool {
    fileprivate var aliases: [String] {
        switch self {
        case .edit: return ["PDF编辑","编辑PDF","改字","编辑文字","修改文字","段落排版","字体","字号","行距","改图片","编辑图片","编辑插图","插图裁剪","图片透明度","翻转图片","替换图片","换图","删除文字","删除图片","移动图片"]
        case .word: return ["office转pdf", "word转pdf", "docx转pdf", "ppt转pdf", "pptx转pdf", "excel转pdf", "xlsx转pdf", "文档转pdf", "md转pdf", "txt转pdf", "markdown转pdf"]
        case .photo: return ["svg转pdf", "jpg转pdf", "png转pdf", "heic转pdf", "照片转pdf", "扫描件转pdf", "长图分页", "长截图", "分页打印"]
        case .text: return ["OCR", "截图转文字", "图片转文字", "识别文字", "文字识别", "扫描件转文字", "pdf转文字", "pdf转txt", "复制文字", "框选取字", "区域识别"]
        case .layout: return Self.sizingNames + LayoutPaper.allCases.map(\.rawValue) + ["小册子","合版","拼版"]
        case .organize: return ["合并", "排序", "旋转", "删除页", "提取页面", "页面管理", "pdf合并", "合并pdf", "交错合并", "双面扫描", "空白页", "删除空白页", "去掉空白页", "重复页", "总览"]
        case .compress: return ["压缩pdf", "pdf压缩", "压缩到指定大小", "目标大小", "缩小pdf", "文件太大"]
        case .split: return ["分割", "分拆", "分页","按书签拆分","分章","按范围拆分","奇偶页","指定大小","按大小拆分","按体积拆分","KB","MB"]
        case .outline: return ["目录","书签","添加书签","章节","outline","bookmark"]
        case .crop: return ["剪裁", "去白边", "裁边", "切边"]
        case .scan: return ["扫描件", "去阴影", "转黑白", "透视", "校正", "矫正", "纠偏", "文档增强"]
        case .resize: return ["压缩图片","图片压缩","改大小","缩小","像素","图片格式","JPG","PNG","HEIC","TIFF","KB","DPI"]
        case .cutout: return ["去背景","去白底","透明背景","换底色","证件照","提取签名","背景移除"]
        case .cards: return ["证件照排版","证件复印","卡片","证件正反面","一寸照","二寸照","六寸相纸","身份证复印"]
        case .join: return ["长页", "拼图", "长pdf"]
        case .mark: return ["水印", "页码", "编号","页眉","页脚","图片水印","连续编号"]
        case .annotate: return ["签名", "印章", "画笔", "批注", "高亮", "标注", "加文字","下划线","波浪线","删除线","划线"]
        case .highlights: return ["重点摘录","导出批注","批注管理","高亮导出","批注汇总","提取标注","备注","摘抄","提取重点","comments","highlights"]
        case .form: return ["填写表格","PDF填表","交互表单","勾选","表单固化","AcroForm"]
        case .redact: return ["涂黑", "脱敏", "打码", "马赛克", "隐私遮盖"]
        case .find: return ["查找", "搜索文字", "替换文字", "批量遮盖", "高亮全部", "编辑文字", "搜索"]
        case .compare: return ["对比","比较","差异","版本","合同","合同对比","合同比对","版本差异","文字对比","PDF比对","diff"]
        case .visual: return ["版面对比","图像比对","图片对比","找不同","版面比较","像素"]
        case .codes: return ["扫码","二维码","条形码","识别二维码","QR","barcode","code128"]
        case .protect: return ["加密", "pdf加密", "密码", "保护pdf"]
        case .clean: return ["清除作者", "隐私", "metadata", "元数据"]
        case .searchable: return ["双层pdf", "扫描件识别"]
        case .raster: return ["转jpg", "转png", "pdf转jpg", "pdf转png", "svg转jpg", "svg转jpeg", "svg转png"]
        case .xlsx: return ["转表格", "图片转excel", "图片转表格", "pdf转表格", "pdf转xlsx", "表格识别", "识别表格", "表格提取"]
        case .markdown: return ["md", "pdf转md", "笔记"]
        case .html: return ["HTML", "转HTML", "web"]
        case .docx: return ["识别文档", "图片转word", "扫描件转word", "pdf转docx"]
        case .pptx: return ["pdf转pptx", "图片转ppt"]
        case .officeFormat: return ["doc转docx","xls转xlsx","ppt转pptx","docx转doc","xlsx转xls","pptx转ppt","odt","ods","odp","Office","批量改格式"]
        case .officeSlim: return ["Word压缩","压缩Word","Excel压缩","压缩Excel","PPT压缩","压缩PPT","Office压缩","压缩文档","文件瘦身","图片压缩","压缩插图","docx压缩","xlsx压缩","pptx压缩"]
        case .sheetRows: return ["Excel汇总","汇总Excel","工作表汇总","按列拆分","按行拆分","表格分类","分类分发","按部门拆分",
                                 "VLOOKUP","XLOOKUP","两表匹配","数据匹配","表格匹配","按列合并","合并明细","表格核对",
                                 "核对差异","对账","Excel对比","Excel去重","清单去重","CSV合并","合并CSV","合并TSV","明细汇总"]
        case .officeAssembly:
            var aliases=["按标题拆分","批量分表","按章节拆分","合并工作簿"]
            for name in ["Word","Excel","PPT","Office","docx","xlsx","pptx","文档","表格","幻灯片","工作表"] {
                aliases+=["合并\(name)","拆分\(name)","\(name)合并","\(name)拆分","\(name)拆合"]
            }
            return aliases
        case .extract: return ["导出图片","嵌入图片","导出插图","批量保存图片","提取原图","图片去重"] +
            ["Word","Excel","PPT","PDF","docx","xlsx","pptx"].flatMap { [$0+"提取图片",$0+"导出图片",$0+"提取原图"] }
        default: return []
        }
    }

    private static let sizingNames = ["调整纸张","纸张","纸张大小","调整大小","页面大小","页面尺寸","统一尺寸","单页缩放","自定义纸张","自定义尺寸"]
    static func sizing(_ query:String) -> LayoutOptions? {
        var term = key(query)
        if term.hasPrefix("pdf") { term.removeFirst(3) }
        guard !term.isEmpty else { return nil }
        let paper = LayoutPaper.allCases.first { key($0.rawValue) == term }
        guard paper != nil || sizingNames.contains(term) else { return nil }
        return LayoutOptions(pattern:.fit,paper:paper ?? .a4,margin:0,
                             customMM:term.hasPrefix("自定义") ? LayoutPaper.a4.millimetres:nil)
    }
    private static func key(_ string: String) -> String {
        let folded = string.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive],
                                    locale: Locale(identifier: "zh_Hans"))
        return folded.lowercased()
            .replacingOccurrences(of: #"\s+to\s+|->|→|转换?[为成]"#, with: "转", options: .regularExpression)
            .replacingOccurrences(of: "jpeg", with: "jpg")
            .filter { !$0.isWhitespace && $0 != "-" }
    }
    static func rasterFormat(_ query: String) -> PictureFormat? {
        let term = key(query)
        if term == "png" || term.hasSuffix("转png") { return .png }
        if term == "jpg" || term.hasSuffix("转jpg") { return .jpg }
        return nil
    }
    private struct Entry {
        let tool: Tool
        let name: String
        let names: [String]
        let help: String
    }
    private static let index: [Entry] = allCases.map { tool in
        let pinyin = tool.title.applyingTransform(.toLatin, reverse: false) ?? tool.title
        let more = tool.aliases + [tool.rawValue, pinyin, "PDF" + tool.title]
        return Entry(tool: tool, name: key(tool.title), names: more.map(key), help: key(tool.detail))
    }

    static func search(_ query: String) -> [Tool] {
        let term = key(query)
        if term.isEmpty { return allCases }
        var results = [(score: Int, order: Int, tool: Tool)]()
        for (order, entry) in index.enumerated() {
            let score: Int
            if entry.name == term || (entry.tool == .layout && sizing(term) != nil) { score = 0 }
            else if entry.names.contains(term) { score = 1 }
            else if entry.name.contains(term) { score = 2 }
            else if entry.names.contains(where: { $0.contains(term) }) { score = 3 }
            else if entry.help.contains(term) { score = 4 }
            else { continue }
            results.append((score, order, entry.tool))
        }
        return results.sorted { ($0.score, $0.order) < ($1.score, $1.order) }.map(\.tool)
    }
}

extension Desk {
    func chooseSearchResult(_ tool: Tool, query: String) {
        searchPresented = false
        let sizing = tool == .layout ? Tool.sizing(query) : nil
        let format = tool == .raster ? Tool.rasterFormat(query) : nil
        if home {
            chosenTool = (tool, sizing, format)
        } else if let sizing {
            sizePages(sizing)
        } else {
            changeTool(tool)
            if let format { options.format = format }
        }
    }
}

struct ToolSearch: View {
    @EnvironmentObject var desk: Desk
    @LocalState private var query = ""
    @LocalState private var cursor = 0
    @FocusState private var focused: Bool
    var matches: [Tool] {
        if query.isEmpty {
            let pins = desk.pinned
            return pins + Tool.allCases.filter { !pins.contains($0) }
        }
        return Tool.search(query)
    }
    func choose(_ tool: Tool) {
        desk.chooseSearchResult(tool, query: query)
    }
    func resultTitle(_ tool: Tool) -> String {
        if tool == .layout, Tool.sizing(query) != nil { return "调整纸张" }
        if tool == .raster, let format = Tool.rasterFormat(query) { return "转 \(format.rawValue)" }
        return tool.title
    }
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 11) {
                Image(systemName: "magnifyingglass").foregroundStyle(Color.dim)
                TextField("搜索工具", text: $query).textFieldStyle(.plain).focused($focused)
                    .onSubmit { if matches.indices.contains(cursor) { choose(matches[cursor]) } }
                Button("取消") { desk.searchPresented = false }.keyboardShortcut(.cancelAction)
                    .font(.system(size: 13)).buttonStyle(.plain).foregroundStyle(Color.dim)
            }.font(.system(size: 18)).padding(19)
            Divider()
            if matches.isEmpty {
                Text("未找到工具").foregroundStyle(Color.dim).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(spacing: 2) {
                            ForEach(Array(matches.enumerated()), id: \.element) { i, option in
                                Button { choose(option) } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: option.symbol).foregroundStyle(option.color).frame(width: 28)
                                        Text(resultTitle(option))
                                            .fontWeight(.medium).fixedSize()
                                        Text(option.detail).font(.callout).foregroundStyle(Color.dim).lineLimit(1)
                                        Spacer(minLength: 4)
                                        if i == cursor { Image(systemName: "return").foregroundStyle(Color.linkInk) }
                                    }.padding(.horizontal, 10).frame(height: 38)
                                        .background(i == cursor ? Color.linkInk.opacity(0.11) : .clear, in: RoundedRectangle(cornerRadius: 8))
                                        .contentShape(Rectangle())
                                }.buttonStyle(.plain).id(option).help(option.detail)
                            }
                        }.padding(9)
                    }.onChange(of: cursor) { _, index in
                        if matches.indices.contains(index) { proxy.scrollTo(matches[index]) }
                    }.onChange(of: query) { _, _ in
                        if let option = matches.first { proxy.scrollTo(option, anchor: .top) }
                    }
                }
            }
        }.frame(width: 525, height: 390).background(Color.paperBG)
            .onAppear { focused = true }.onChange(of: query) { _,_ in cursor = 0 }
            .onKeyPress(.upArrow) { cursor = max(0, cursor - 1); return .handled }
            .onKeyPress(.downArrow) { cursor = max(0, min(matches.count - 1, cursor + 1)); return .handled }
    }
}
