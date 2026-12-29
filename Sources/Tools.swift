import SwiftUI

enum Tool: String, CaseIterable, Identifiable {
    case word, photo, docx, xlsx, pptx, raster, longImage, text
    case organize, split, crop, join, compress, mark, searchable
    case protect, clean
    case extract
    case layout
    case slice
    case annotate
    case highlights
    case edit
    case redact
    case csv
    case html
    case markdown
    case rtf
    case scan
    case resize
    case cutout
    case cards
    case find
    case compare
    case visual
    case form
    case codes
    case outline
    case officeFormat
    case officeSlim
    case officeAssembly
    case sheetRows
    var id: Self { self }

    static let grid: [[Tool]] = [
        [.word, .docx, .xlsx, .pptx, .raster, .longImage, .text],
        [.organize, .split, .crop, .join, .compress, .mark, .searchable]
    ]
    struct Info {
        let title: String
        let symbol: String
        let tint: Tint
        let help: String
        let direct: Bool
        init(_ title: String, _ symbol: String, _ tint: Tint, _ help: String, direct: Bool = true) {
            self.title = title
            self.symbol = symbol
            self.tint = tint
            self.help = help
            self.direct = direct
        }
    }
    enum Tint {
        case red, blue, green, orange, teal, purple, indigo
        var color: Color {
            switch self {
            case .red: return .paper(0xCB4354, 0xFF8D99)
            case .blue: return .paper(0x296BDD, 0x7FB5FF)
            case .green: return .paper(0x12805A, 0x53CDA5)
            case .orange: return .paper(0xC85D2B, 0xFFAB78)
            case .teal: return .paper(0x098493, 0x5ECBD9)
            case .purple: return .paper(0x8652CA, 0xC299FF)
            case .indigo: return .linkInk
            }
        }
    }
    private var info: Info {
        switch self {
        case .word: return Info("转 PDF", "doc.richtext", .red, "Word、Excel、PPT、文字、Markdown 或图片转 PDF")
        case .photo: return Info("图片转 PDF", "photo.on.rectangle", .teal, "图片合成多页 PDF，支持长截图自动分页")
        case .docx: return Info("转 Word", "doc.text", .blue, "提取可编辑文字和简单表格，扫描件自动识别")
        case .xlsx: return Info("转 Excel", "tablecells", .green, "提取表格，可将跨页清单合到同一张表")
        case .pptx: return Info("转 PPT", "rectangle.on.rectangle.angled", .orange, "每页一张幻灯片，支持还原原貌或提取可编辑文字")
        case .raster: return Info("转图片", "photo", .teal, "将 PDF 或 SVG 转成 JPG 或 PNG")
        case .longImage: return Info("转长图", "rectangle.portrait.on.rectangle.portrait", .purple, "多页合成一张图片")
        case .text: return Info("提取文字", "text.viewfinder", .indigo, "识别 PDF、扫描件和图片中的文字，保存 TXT")
        case .organize: return Info("合并整理", "square.stack.3d.up", .indigo, "合并、排序、旋转、提取页面")
        case .split: return Info("拆分", "scissors", .orange, "按体积、页数、范围、书签或奇偶页拆成多份 PDF")
        case .crop: return Info("裁剪", "crop", .red, "框选或自动裁去白边", direct: false)
        case .join: return Info("拼接", "rectangle.split.2x1", .teal, "将多页拼成一页 PDF")
        case .compress: return Info("压缩", "arrow.down.right.and.arrow.up.left", .green, "压缩 PDF。只拖入 DOCX、XLSX、PPTX 时保留 Office 格式")
        case .mark: return Info("水印页码", "drop", .blue, "文字或图片水印、页眉页脚、连续页码", direct: false)
        case .searchable: return Info("可搜索 PDF", "doc.text.magnifyingglass", .purple, "OCR 识别扫描件，添加可搜索文字层")
        case .protect: return Info("设置密码", "lock.doc", .green, "设置 PDF 打开密码，另存加密副本", direct: false)
        case .clean: return Info("清理属性", "eraser", .orange, "清除文档属性和 XMP。保留正文及批注。")
        case .extract: return Info("提取图片", "photo.stack", .teal, "筛选并保存 PDF、Word、Excel 和 PPT 里的原图", direct: false)
        case .layout: return Info("多页合一", "square.grid.2x2", .indigo, "单页缩放、自定义纸张、拼版和小册子", direct: false)
        case .slice: return Info("分割页面", "rectangle.split.2x2", .purple, "切开双页扫描件，或把整页分成多格", direct: false)
        case .annotate: return Info("填写签名", "signature", .blue, "填写文字、打勾、画线、手写签名或插入图片", direct: false)
        case .highlights: return Info("导出重点","text.bubble",.purple,"汇总 PDF 里的高亮、划线与备注")
        case .edit: return Info("编辑图文", "pencil.and.outline", .blue, "修改 PDF 原有文字、替换图片、移动或删除对象", direct:false)
        case .redact: return Info("遮盖信息", "rectangle.and.pencil.and.ellipsis", .red, "框选私密内容，另存为不含原文字层的图片型 PDF", direct: false)
        case .csv: return Info("转 CSV", "tablecells.badge.ellipsis", .green, "导出 UTF-8 表格，公式样式的内容按文字保护")
        case .html: return Info("转网页", "safari", .blue, "生成可离线阅读的 HTML 文字和表格")
        case .markdown: return Info("转 Markdown", "text.alignleft", .indigo, "将段落和简单表格保存为 Markdown 笔记")
        case .rtf: return Info("转 RTF", "doc.plaintext", .purple, "导出可用文本编辑打开的富文本")
        case .scan: return Info("扫描增强", "doc.viewfinder", .teal, "自动找边、拉正拍照件，支持手调四角和可搜索 PDF", direct: false)
        case .resize: return Info("改图尺寸", "arrow.up.left.and.down.right.magnifyingglass", .teal, "批量调整像素、转格式，也可指定 JPG 体积上限", direct: false)
        case .cutout: return Info("智能抠图", "person.crop.rectangle", .purple, "保留主体、去白底、局部擦除或换证件照背景，输出 PNG", direct: false)
        case .cards: return Info("证件排版", "person.text.rectangle", .orange, "正反面放在同一张 A4，或在六寸相纸排一寸、二寸照片", direct: false)
        case .find: return Info("查找替换", "text.magnifyingglass", .blue, "跨页查找、批量改原文、高亮或遮盖", direct: false)
        case .compare: return Info("文档比对", "rectangle.split.2x1", .purple, "逐字比较两份文件或两页文字，导出离线 HTML 报告", direct: false)
        case .visual: return Info("页面比对", "rectangle.on.rectangle", .teal, "并排标出版面、图片和印章变化，导出 PDF", direct: false)
        case .form: return Info("填写表单", "list.bullet.rectangle", .blue, "填写 PDF 交互字段、单选和勾选，可另存固定版", direct: false)
        case .codes: return Info("识别条码", "qrcode.viewfinder", .indigo, "读取二维码与条形码，可复制或批量导出 CSV", direct: false)
        case .outline: return Info("书签目录", "bookmark", .orange, "编辑多级目录、页内书签与跳转位置", direct: false)
        case .officeFormat: return Info("格式互转", "arrow.triangle.2.circlepath", .blue, "按文件批量转换新版、旧版 Office 和 OpenDocument，保留可编辑内容", direct: false)
        case .officeSlim: return Info("文档瘦身","doc.zipper",.green,"压缩 Word、Excel、PPT 中的照片和插图，保留原格式")
        case .officeAssembly: return Info("文档拆合","rectangle.2.swap",.blue,"多份同类文件合并，单份 Word 按章、PPT 按页、Excel 按表拆分")
        case .sheetRows: return Info("表格汇总","tablecells",.green,"Excel、CSV、TSV 按列合并、分类拆分、匹配或核对差异")
        }
    }
    var title: String { info.title }
    var detail: String { info.help }
    var symbol: String { info.symbol }
    var color: Color { info.tint.color }
    var canRunDirectly: Bool { info.direct }
    var usesCorrections: Bool { [.text, .docx, .xlsx, .csv, .markdown, .html, .rtf].contains(self) }
    var composite: Bool { self == .join || self == .longImage }
    var comparison: Bool { self == .compare || self == .visual }
    var supportsClip:Bool {
        switch self {
        case .word,.photo,.organize,.split,.crop,.join,.compress,.mark,.protect,.clean,
             .layout,.slice,.annotate,.edit,.find,.outline: return true
        default: return false
        }
    }
    var paged: Bool { composite || self == .cards || self == .layout || self == .visual }
    var imageOutput: Bool { self == .raster || self == .longImage }
    var perPageOnly: Bool { self == .raster || self == .resize || self == .cutout }
    var printable: Bool { pdfOutput && self != .protect }
    var pdfOutput: Bool { !usesCorrections && !perPageOnly && ![.pptx, .longImage, .extract, .compare, .codes, .officeFormat, .officeSlim, .officeAssembly, .sheetRows, .highlights].contains(self) }
    var readsOfficeDirectly:Bool { self == .extract || self == .officeAssembly || self == .sheetRows }
    var inputTypes: [String] {
        if self == .edit { return ["pdf"] + Self.documents }
        if self == .officeFormat { return Self.office }
        if self == .officeSlim || self == .officeAssembly { return OfficeParts.extensions }
        if self == .sheetRows { return RowBook.types }
        if self == .extract { return ["pdf"] + OfficeParts.extensions }
        return self == .form || self == .highlights ? ["pdf"] : Self.allExtensions
    }
    static let bitmaps = ["jpg","jpeg","png","heic","heif","tiff","tif","bmp","webp"]
    static let pictures = bitmaps + ["svg"]
    static let office = ["doc","docx","xls","xlsx","ppt","pptx","rtf","odt","ods","odp"]
    static let documents = office + TextInput.types + TextInput.delimited
    static let allExtensions = ["pdf"] + pictures + documents
    static func detect(_ urls: [URL]) -> Tool {
        if !urls.isEmpty && urls.allSatisfy({ $0.pathExtension.lowercased() == "svg" }) { return .raster }
        if urls.allSatisfy({ documents.contains($0.pathExtension.lowercased()) }) { return .word }
        if urls.allSatisfy({ pictures.contains($0.pathExtension.lowercased()) }) { return .photo }
        return .organize
    }
    static func resolved(_ request: Tool?, files: [URL]) -> Tool {
        if request == .compress,!files.isEmpty,files.allSatisfy({ OfficeParts.extensions.contains($0.pathExtension.lowercased()) }) {
            return .officeSlim
        }
        let detected = detect(files)
        if request == .word && detected != .word { return detected == .raster ? .photo : detected }
        return request ?? detected
    }
    static func shouldRun(_ request: Tool?, files: [URL]) -> Bool {
        let tool = resolved(request, files: files)
        if tool == .sheetRows { return Set(files).count>1 }
        if tool == .officeAssembly {
            return Set(files).count>1 && Set(files.map { $0.pathExtension.lowercased() }).count==1
        }
        return tool.canRunDirectly && !(tool == .organize && files.count == 1)
    }
}

struct MarkOptions: Equatable {
    enum Mode: String, CaseIterable { case text = "文字", image = "图片" }
    enum NumberStyle: String, CaseIterable { case fraction = "1 / 8", current = "1", chinese = "第 1 页 / 共 8 页", serial = "0001" }
    enum Position: String, CaseIterable {
        case center = "底部居中", left = "左下角", right = "右下角", outside = "双面外侧"
        case topLeft = "左上角", top = "顶部居中", topRight = "右上角"
        var isTop: Bool { [.topLeft,.top,.topRight].contains(self) }
        func side(_ index:Int) -> Int {
            if self == .outside { return index.isMultiple(of:2) ? -1 : 1 }
            if self == .topLeft || self == .left { return -1 }
            if self == .topRight || self == .right { return 1 }
            return 0
        }
    }
    var text = ""
    var opacity: CGFloat = 0.18
    var tiled = true
    var numbered = false
    var mode: Mode = .text
    var logo: Data?
    var angle: CGFloat = 30
    var scale: CGFloat = 1
    var color: NoteColor = .black
    var prefix = ""
    var firstNumber = 1
    var numberStyle: NumberStyle = .fraction
    var position: Position = .center
    var skipCover = false
    var header = ""
    var footer = ""
    var caption: String { mode == .text ? text.split(whereSeparator:\.isNewline).joined(separator:" ").trimmingCharacters(in:.whitespaces) : "" }
    var hasWatermark: Bool { opacity > 0 && (!caption.isEmpty || (mode == .image && logo != nil)) }
    var numberIssue:String? {
        numbered && !(0...999_999).contains(firstNumber) ? "起始号码应为 0 到 999999。" : nil
    }
    var usable: Bool { numbered ? numberIssue==nil : hasWatermark || !(header+footer).trimmingCharacters(in:.whitespacesAndNewlines).isEmpty }
    func number(at index:Int,total:Int) -> String {
        guard numbered, numberIssue==nil, !skipCover || index > 1 else { return "" }
        let skip = skipCover ? 1 : 0
        let page = firstNumber + index - 1 - skip
        let count = max(1,total-skip)
        switch numberStyle {
        case .fraction: return prefix + "\(page) / \(count)"
        case .current: return prefix + "\(page)"
        case .chinese: return prefix + "第 \(page) 页 / 共 \(count) 页"
        case .serial: return prefix + String(format:"%04ld",page)
        }
    }
    func apply(_ input: URL, to output: URL) throws {
        guard usable else { throw DeskError("请设置水印、页码、页眉或页脚。") }
        try PDFEffects.mark(input,to:output,options:self)
    }
}
