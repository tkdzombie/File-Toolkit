import SwiftUI

struct Editor: View {
    @EnvironmentObject var desk: Desk
    let tool: Tool
    let page: Sheet
    private var shortcuts:[Tool] {
        if tool == .sheetRows {
            if desk.pages.allSatisfy({ desk.original($0).pathExtension.lowercased()=="xlsx" }) {
                return [.officeAssembly,.word,.officeSlim,.officeFormat,.extract,.compare,.visual]
            }
            return [.word,.xlsx,.csv,.docx,.compare,.visual,.organize]
        }
        if tool == .officeAssembly {
            if desk.pages.allSatisfy({ desk.original($0).pathExtension.lowercased()=="xlsx" }) {
                return [.sheetRows,.word,.officeSlim,.officeFormat,.extract,.compare,.visual]
            }
            return [.word,.officeSlim,.officeFormat,.extract,.compare,.visual,.organize]
        }
        return [.docx,.raster,.text,.compress,.crop,.split,.join]
    }
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                IconButton("chevron.left", "返回首页") { desk.requestHome() }
                if !desk.pending.isEmpty {
                    Menu("等待 \(desk.pending.count) 项") {
                        Button("处理下一项") { desk.requestHome() }
                        Divider()
                        ForEach(desk.pending) { task in
                            Menu(task.summary) {
                                Button("优先处理") { desk.prioritize(task.id) }
                                    .disabled(desk.pending.first?.id == task.id)
                                Button("移出队列") { desk.removePending(task.id) }
                            }
                        }
                        Divider()
                        Button("清空等待队列") { desk.cancelAll() }
                    }.fixedSize().help("继续、调整顺序或移除等待中的文件")
                }
                Menu {
                    Button("搜索工具…") { desk.searchPresented = true }
                    Divider()
                    ForEach(ToolGroup.allCases.filter { $0 != .common }) { group in
                        Menu(group.rawValue) {
                            ForEach(group.items) { option in
                                Button { desk.changeTool(option) } label: {
                                    Label(option.title, systemImage: option == tool ? "checkmark" : option.symbol)
                                }
                            }
                        }
                    }
                } label: {
                    Label(tool == .layout && desk.options.layout.pattern == .fit ? "调整纸张":tool.title,
                          systemImage:tool.symbol).font(.system(size: 15, weight: .semibold))
                }.menuStyle(.borderlessButton).menuIndicator(.visible).fixedSize().help("切换工具")
                Spacer()
                ForEach(shortcuts) { option in
                    Button { desk.changeTool(option) } label: {
                        VStack(spacing: 4) {
                            Image(systemName: option.symbol).font(.system(size: 16, weight: .medium))
                            Text(option.title).font(.system(size: 11, weight: .medium))
                        }.frame(width: 55, height: 46)
                            .foregroundStyle(option == tool ? Color.linkInk : Color.ink)
                            .background(option == tool ? Color.linkInk.opacity(0.11) : .clear, in: RoundedRectangle(cornerRadius: 9))
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain).help(option == .compress ? "压缩为 PDF" : option.detail)
                }
                Spacer()
                IconButton("arrow.uturn.backward", "撤销 ⌘Z") { desk.undo() }.disabled(desk.history.isEmpty)
                IconButton("arrow.uturn.forward", "重做 ⇧⌘Z") { desk.redo() }.disabled(desk.future.isEmpty)
                IconButton("doc.on.clipboard", "粘贴 ⌘V") { desk.pasteFiles() }
                IconButton("plus", "添加文件 ⌘O") { desk.chooseFiles() }
                IconButton("questionmark.circle", "帮助") { desk.help = true }
            }.padding(.horizontal, 14).frame(height: 61)
            Divider()
            HStack(spacing: 0) {
                if tool == .extract {
                    MediaGallery()
                } else if tool == .officeAssembly {
                    AssemblyEditor()
                } else if tool == .sheetRows {
                    RowEditor()
                } else {
                    if desk.overview {
                        PageBoard()
                    } else {
                        PageRail(page: page)
                        Divider()
                        PreviewArea(page: page, tool: tool)
                    }
                    Divider()
                    if desk.area != nil { AreaInspector(page:page) }
                    else { Inspector(tool: tool, page: page) }
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
            if let file = desk.visibleResult {
                Divider()
                ResultBar(file: file)
            }
        }
    }
}

struct Inspector: View {
    @EnvironmentObject var desk: Desk
    let tool: Tool
    let page: Sheet
    private var selection: [Int]? { try? PageSelection.parse(desk.options.range, count: desk.pages.count) }
    private var suffix: String {
        if tool == .officeFormat || tool == .officeSlim {
            guard let job = try? desk.job(), job.bySource.count == 1 else { return "Office" }
            return job.suffix.uppercased()
        }
        return ExportJob(pages: [], tool: tool, options: desk.options, originals: [:]).suffix.uppercased()
    }
    private var ready: Bool { selection != nil && (tool != .resize || desk.options.photo.valid) && (tool != .mark || desk.options.mark.usable) &&
        (!tool.supportsDelivery || !desk.options.delivery.active || (try? desk.job()) != nil) &&
        (tool != .protect || desk.options.validPassword) && (tool != .slice || desk.options.slice.valid) &&
        (tool != .compress || desk.options.compressionValid) && (tool != .layout || desk.options.layout.problem == nil) &&
        (![.redact, .compare, .visual, .form, .split, .outline, .mark, .officeFormat, .officeSlim].contains(tool) || (try? desk.job()) != nil) }
    var body: some View {
        let matched = officeMatches
        let flowing = tool != .docx || desk.options.wordLayout == .flow
        let worksheet = (tool == .xlsx || tool == .csv) && TableVision.available
        let tables = worksheet && desk.options.worksheets.tablesOnly
        let directOffice = matched.count > 0 && matched.count == matched.total && desk.options.preserveOffice && !desk.options.forceOCR && flowing && !tables
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 19) {
                    if tool == .crop { CropSettings(page:page) }
                    if tool == .edit { ContentControls(page:page) }
                    if ((tool == .organize || tool == .word) && !page.isPicture) || (tool == .photo && page.isPaginatedPhoto) {
                        DocumentShortcuts(page:page,tool:tool)
                    }
                    if tool == .annotate || tool == .redact { NoteControls(page: page) }
                    if tool == .find { FindControls() }
                    if tool == .form { FormControls() }
                    if tool == .officeFormat { OfficeControls() }
                    if tool == .officeSlim { OfficeSlimControls() }
                    if tool == .outline { OutlineControls(page:page) }
                    if tool == .codes { CodeReaderControls(page:page) }
                    if tool == .highlights { ExcerptControls(page:page) }
                    if tool.comparison { CompareControls() }
                    if tool == .layout { printLayout }
                    if tool == .slice { slicing }
                    if tool == .scan { ScanControls(page: page) }
                    if tool == .resize { PhotoControls(options: $desk.options.photo) }
                    if tool == .cutout { CutoutControls(page:page) }
                    if tool == .cards { CardControls(options:$desk.options.cards) }
                    if tool.composite { joining }
                    if tool.imageOutput { raster }
                    if tool == .mark { watermark }
                    if tool == .protect {
                        field("打开密码") {
                            SecureField("输入新密码", text: $desk.options.password)
                            SecureField("再次输入", text: $desk.options.confirmation)
                            Text((desk.options.confirmation.isEmpty ? nil : desk.options.passwordIssue) ?? "请妥善保管，忘记后无法找回。")
                                .font(.caption).foregroundStyle(Color.dim).fixedSize(horizontal: false, vertical: true)
                        }.textFieldStyle(.roundedBorder).controlSize(.large)
                    }
                    if tool == .compress { CompressionControls() }
                    if tool == .split { SplitControls() }
                    if matched.count > 0 {
                        field("Office 原件") {
                            Toggle("保留可编辑结构",isOn:Binding(get:{
                                desk.options.preserveOffice && !desk.options.forceOCR && flowing && !tables
                            },set:{ value in
                                desk.options.preserveOffice = value
                                if value { desk.options.forceOCR = false }
                                if value && tool == .docx { desk.options.wordLayout = .flow }
                                if value && tool == .xlsx { desk.options.worksheets.tablesOnly = false }
                            }))
                            if desk.options.preserveOffice && !desk.options.forceOCR && flowing && !tables {
                                Text("\(matched.count) 份整件直转，含隐藏内容。同格式复制。")
                                    .font(.caption).foregroundStyle(Color.dim).fixedSize(horizontal:false,vertical:true)
                            }
                        }
                    }
                    if tool == .docx && !directOffice {
                        field("版式") {
                            Picker("版式",selection:$desk.options.wordLayout) {
                                ForEach(WordLayout.allCases,id:\.self) { Text($0.rawValue).tag($0) }
                            }.pickerStyle(.segmented).labelsHidden()
                            let mode = desk.options.wordLayout
                            Text(mode == .flow ? "可编辑段落和简单表格，支持校对。" :
                                    mode == .boxes ? "按原位放置可编辑文字，适合纯色底。请核对排版。" : "保留页面外观，文字不可编辑。")
                                .font(.caption).foregroundStyle(Color.dim).fixedSize(horizontal:false,vertical:true)
                            if mode == .boxes && desk.pages.contains(where:{ $0.turns % 4 != 0 }) {
                                Text("手动旋转的页面保留为图片。").font(.caption).foregroundStyle(Color.orange)
                            }
                        }
                    } else if (tool.usesCorrections && !directOffice) || [.searchable, .clean].contains(tool) {
                        Text(tool.detail).font(.callout).foregroundStyle(Color.dim).fixedSize(horizontal: false, vertical: true)
                    }
                    if tool == .pptx && !directOffice {
                        field("幻灯片") {
                            Picker("幻灯片", selection: $desk.options.editableSlides) {
                                Text("整页图片").tag(false)
                                Text("可编辑文字").tag(true)
                            }.pickerStyle(.segmented).labelsHidden()
                            if desk.options.editableSlides {
                                Text("适合纯色背景。文字和排版需校对。").font(.caption).foregroundStyle(Color.dim)
                            }
                        }
                    }
                    if worksheet && !directOffice {
                        field("识别范围") {
                            Picker("识别范围",selection:$desk.options.worksheets.tablesOnly) {
                                Text("全部内容").tag(false)
                                Text("仅表格").tag(true)
                            }.pickerStyle(.segmented).labelsHidden()
                        }
                    }
                    if !directOffice && (tool != .docx || desk.options.wordLayout != .image) && (tool.usesCorrections || tool == .searchable || (tool == .pptx && desk.options.editableSlides)) {
                        if !tables || !page.isPicture {
                        Toggle("重新识别整页", isOn: $desk.options.forceOCR)
                            .help("忽略 PDF 文字层，用本机 OCR 重新识别。导出可搜索 PDF 时会生成图片副本。")
                        }
                        if tool.usesCorrections && flowing {
                            let revised = (tables ? page.tableCorrection : page.correction) != nil
                            Button { desk.proofread() } label: {
                                Label(revised ? "本页已校对" : "校对本页", systemImage: revised ? "checkmark.circle" : "pencil.line")
                                    .frame(maxWidth: .infinity)
                            }.controlSize(.large)
                                .help(tables ? "仅用于表格导出。旋转、裁剪或签注后需重新校对。" :
                                      "确认后将使用校对内容。旋转、裁剪或签注后需重新校对。")
                                .contextMenu {
                                    if revised {
                                        Button("清除本页校对") { desk.setCorrection(nil,id:page.id,tablesOnly:tables) }
                                    }
                                }
                        }
                    }
                    if tool == .text {
                        Button { desk.copyText() } label: {
                            Label("复制文字", systemImage: "doc.on.doc").frame(maxWidth: .infinity)
                        }.controlSize(.large).disabled(!ready)
                    }
                    if tool == .xlsx && !directOffice {
                        if desk.pages.count > 1 && desk.options.grouping != .perPage {
                            field("工作表") {
                                Picker("工作表",selection:$desk.options.worksheets.combine) {
                                    Text("每页一张").tag(false)
                                    Text("合为一张").tag(true)
                                }.pickerStyle(.segmented).labelsHidden()
                                if desk.options.worksheets.combine {
                                    Toggle("合并重复表头",isOn:$desk.options.worksheets.skipRepeatedHeader)
                                        .help("仅移除后续各页和第一页完全相同的多列首行，并为表头开启筛选。")
                                }
                            }
                        }
                        Toggle("数字可计算", isOn: $desk.options.numericCells)
                            .help("识别整数和小数。前导零、长编号和公式仍为文本。")
                    }
                    if desk.hasImages && [.word,.photo,.organize,.mark,.join,.longImage].contains(tool) { formatting }
                    if desk.hasImages && [.word,.photo,.organize].contains(tool) {
                        Button { desk.paginatePhotos() } label: {
                            Label("长图分页 · " + (desk.options.paper == .letter ? "Letter" : "A4"),
                                  systemImage:"rectangle.split.1x2").frame(maxWidth:.infinity)
                        }.controlSize(.large)
                            .help("仅处理选中的长图，优先在空白处分页。⌘Z 可撤销。")
                            .disabled(selection == nil)
                    }
                    if tool.composite && desk.sourceCount > 1 {
                        field("输出") {
                            Picker("输出",selection:$desk.options.grouping) {
                                Text("拼成一张").tag(Grouping.together)
                                Text("按文件拼接").tag(Grouping.perSource)
                            }.pickerStyle(.segmented).labelsHidden()
                        }
                    }
                    if !tool.composite && !tool.perPageOnly && ![.split,.extract,.form,.codes,.outline,.officeFormat,.officeSlim,.highlights].contains(tool) && !tool.comparison && desk.pages.count > 1 {
                        field("输出") {
                            Picker("输出", selection: $desk.options.grouping) {
                                ForEach(Grouping.allCases, id: \.self) { value in Text(value.rawValue).tag(value) }
                            }.labelsHidden().pickerStyle(.segmented)
                        }
                    }
                    if tool == .organize && !desk.options.clipToPixels && !desk.options.delivery.style.imageOnly && desk.options.grouping == .together &&
                       desk.sourceCount > 1 && !desk.pages.contains(where:\.covered) {
                        Toggle("用文件名创建书签",isOn:$desk.options.bookmarkSources)
                    }
                    if desk.pages.count > 1 && ![.form,.officeFormat,.officeSlim].contains(tool) && (tool != .split || desk.options.splitMode != .ranges || !desk.options.range.isEmpty) { rangeField }
                    if tool == .form && !desk.options.range.isEmpty {
                        Button("使用全部页面填表") { desk.options.range = "" }
                    }
                    if tool.supportsClip && (tool == .crop || tool == .slice || desk.options.clipToPixels ||
                                             desk.pages.contains(where:\.hasCrop)) { ClipOutputControl() }
                }.padding(18).frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            VStack(spacing: 11) {
                if tool.supportsDelivery { DeliveryButton() }
                let job = try? desk.job(editingDelivery: true)
                let output = desk.area == nil ? job?.outputName : nil
                if let output {
                    OutputNameRow(names: desk.outputNames, name: output)
                }
                HStack(spacing:4) {
                    DestinationPicker()
                    if DragPreset.capture(tool,desk.options) != nil || desk.presets[tool] != nil {
                        Menu {
                            Button(tool == .photo && desk.pages.contains(where:\.isPaginatedPhoto)
                                   ? "记住设置，下次长图自动分页"
                                   : (desk.presets[tool] == nil ? "记住设置，下次拖入使用" : "更新拖入设置")) {
                                desk.savePreset()
                            }.disabled(!ready || DragPreset.capture(tool,desk.options) == nil)
                            if let saved = desk.presets[tool] {
                                Button("套用已存设置") {
                                    saved.apply(to:&desk.options)
                                    if saved.paginates { desk.paginatePhotos() }
                                }
                                Button("清除拖入设置") { desk.clearPreset(tool) }
                            }
                        } label: {
                            Label("拖入设置",systemImage:desk.presets[tool] == nil ? "bolt" : "bolt.fill").labelStyle(.iconOnly)
                                .frame(width:24,height:26)
                        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                            .accessibilityLabel("拖入设置").help("记住此工具的设置，拖入时使用。不记录页码、选区和文件内容。")
                    }
                    Spacer(minLength:0)
                    if let selection {
                        if (tool.composite || tool == .split || tool == .officeFormat || tool == .officeSlim), let job {
                            Text(job.sizedParts ? "\(selection.count) 页" : "\(job.groups.count) 份").font(.callout).foregroundStyle(Color.dim)
                        } else if (tool.paged || tool == .slice), let job {
                            Text("\(job.groups.reduce(0) { $0 + job.outputCount($1) }) 页").font(.callout).foregroundStyle(Color.dim)
                        } else { Text("\(selection.count) 页").font(.callout).foregroundStyle(Color.dim) }
                    }
                    else { Text("页码有误").foregroundStyle(.red) }
                }
                HStack(spacing: 6) {
                    Button { desk.quickSave() } label: {
                        Text(tool == .officeSlim ? "导出瘦身副本" : "导出 \(suffix)").frame(maxWidth: .infinity)
                    }.buttonStyle(FilledButton()).help("快速导出 ⌘S")
                        .modifier(ValidOutputName(names: desk.outputNames, name: output))
                    if tool.printable { IconButton("printer", "打印… ⌘P") { desk.printDocument() } }
                    IconButton("square.and.arrow.up", "另存为 ⇧⌘S") { desk.chooseOutput() }
                }.disabled(!ready)
            }.padding(16)
        }.frame(width: 235)
    }
    private func field<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(label).font(.system(size: 13, weight: .semibold))
            content()
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    private var rangeField: some View {
        field(tool == .find ? "查找与导出页码" : "导出页码") {
            TextField("全部，或 \(PageSelection.example(desk.pages.count))",text:$desk.options.range)
                .textFieldStyle(.roundedBorder).controlSize(.large)
            HStack(spacing: 13) {
                Button("全部") { desk.options.range = "" }
                if !tool.composite { Button("当前") { desk.options.range = String(desk.index + 1) } }
                Button("奇数") { setParity(1) }
                Button("偶数") { setParity(2) }
            }.font(.callout).buttonStyle(.plain).foregroundStyle(Color.linkInk)
        }
    }
    private func setParity(_ start: Int) {
        desk.options.range = stride(from: start, through: desk.pages.count, by: 2).map(String.init).joined(separator: ",")
    }
    private func scale(_ label: String, _ binding: Binding<CGFloat>) -> some View {
        VStack(spacing: 5) {
            HStack {
                Text(label).font(.system(size: 13, weight: .semibold))
                Spacer()
                Text("\(Int(binding.wrappedValue)) pt").foregroundStyle(Color.dim).monospacedDigit()
            }
            Slider(value: binding, in: 0...72, step: 1).accessibilityLabel(label)
        }
    }
    @ViewBuilder private var formatting: some View {
        field("纸张") {
            Picker("纸张", selection: $desk.options.paper) {
                Text("原尺寸").tag(PaperSize.original)
                Text("A4").tag(PaperSize.a4)
                Text("Letter").tag(PaperSize.letter)
            }.pickerStyle(.segmented).labelsHidden()
        }
        scale("页边距", $desk.options.margin)
    }
    @ViewBuilder private var joining: some View {
        field("方向") {
            Picker("方向", selection: $desk.options.join) {
                Text("纵向").tag(JoinMode.vertical)
                Text("横向").tag(JoinMode.horizontal)
            }.pickerStyle(.segmented).labelsHidden()
        }
        scale("间距", $desk.options.gap)
    }
    @ViewBuilder private var raster: some View {
        field("格式") {
            Picker("格式", selection: $desk.options.format) {
                ForEach(PictureFormat.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented).labelsHidden()
        }
        field(tool == .longImage ? (desk.options.join == .vertical ? "宽度上限" : "高度上限") : "长边") {
            Picker("像素", selection: $desk.options.pixels) {
                ForEach([1200, 1800, 2400, 3600, 4800], id: \.self) { Text("\(String($0)) px").tag($0) }
            }.labelsHidden()
        }
    }
    @ViewBuilder private var printLayout: some View {
        field("每张纸") {
            Picker("排版", selection: $desk.options.layout.pattern) {
                ForEach(LayoutPattern.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.labelsHidden()
            PaperControls(layout:$desk.options.layout)
        }
        scale("页边距", $desk.options.layout.margin)
        if desk.options.layout.pattern != .fit { scale("间距", $desk.options.layout.gap) }
        Toggle("添加边框", isOn: $desk.options.layout.border)
        if desk.options.layout.pattern == .booklet {
            Toggle("右侧装订", isOn: $desk.options.layout.rightToLeft)
            Text("双面打印时选择短边翻转。").font(.caption).foregroundStyle(Color.dim)
        }
    }
    @ViewBuilder private var slicing: some View {
        field("分割页面") {
            HStack {
                Button("左右") { desk.options.slice = SliceOptions() }
                Button("上下") { desk.options.slice = SliceOptions(columns: 1, rows: 2) }
                Button("四格") { desk.options.slice = SliceOptions(columns: 2, rows: 2) }
            }
            Stepper("\(desk.options.slice.columns) 列", value: $desk.options.slice.columns, in: 1...6)
            Stepper("\(desk.options.slice.rows) 行", value: $desk.options.slice.rows, in: 1...6)
        }
        if desk.options.slice.columns == 2 {
            field("分割位置  \(Int((desk.options.slice.cutX * 100).rounded()))%") {
                Slider(value: $desk.options.slice.cutX, in: 0.05...0.95, step: 0.01)
            }
        }
        if desk.options.slice.rows == 2 {
            field("分割高度  \(Int((desk.options.slice.cutY * 100).rounded()))%") {
                Slider(value: $desk.options.slice.cutY, in: 0.05...0.95, step: 0.01)
            }
        }
        if desk.options.slice.columns > 1 { Toggle("从右向左", isOn: $desk.options.slice.reverse) }
    }
    private var watermark: some View { MarkControls(value:$desk.options.mark) }
}
