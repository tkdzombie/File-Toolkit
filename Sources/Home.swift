import UniformTypeIdentifiers
import SwiftUI
typealias LocalState<Value> = SwiftUI.State<Value>

extension Color {
    init(hex: Int) {
        self.init(red: Double((hex >> 16) & 255) / 255, green: Double((hex >> 8) & 255) / 255, blue: Double(hex & 255) / 255)
    }
    static let brand = Color(hex: 0x5355D9)
    static func paper(_ day: Int, _ night: Int) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let hex = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? night : day
            return NSColor(srgbRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
        })
    }
    static let linkInk = paper(0x4B4DCA, 0xA9AEFF)
    static let ink = paper(0x212338, 0xF1F1FA)
    static let dim = paper(0x656B80, 0xACB0C4)
    static let paperBG = paper(0xFEFEFF, 0x212127)
    static let deskBG = paper(0xEEEFF5, 0x15151A)
    static let pale = paper(0xF6F7FB, 0x292931)
    static let line = paper(0xE6E7EE, 0x3A3A43)
}
struct FilledButton: ButtonStyle {
    var height:CGFloat = 38
    @Environment(\.isEnabled) var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 14, weight: .semibold))
            .foregroundStyle(.white).padding(.horizontal, 18).frame(height:height)
            .background(Color.brand.opacity(configuration.isPressed ? 0.82 : 1), in: RoundedRectangle(cornerRadius: 10))
            .opacity(enabled ? 1 : 0.45)
    }
}
struct IconButton: View {
    let symbol: String
    let title: String
    let action: () -> Void
    @LocalState private var hover = false
    @Environment(\.isEnabled) var enabled
    init(_ symbol: String, _ title: String, action: @escaping () -> Void) {
        self.symbol = symbol; self.title = title; self.action = action
    }
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 14, weight: .medium))
                .foregroundStyle(Color.ink.opacity(enabled ? 0.86 : 0.3))
                .frame(width: 30, height: 30)
                .background(Color.primary.opacity(hover && enabled ? 0.07 : 0), in: RoundedRectangle(cornerRadius: 7))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { hover = $0 }.help(title).accessibilityLabel(title)
    }
}

private struct PaperFan: View {
    var body: some View {
        ZStack {
            ForEach(0..<3, id: \.self) { n in
                Circle().stroke(Color.brand.opacity(0.075), lineWidth: 1)
                    .frame(width: 212 + CGFloat(n) * 67)
            }
            document(0x2768DB, "DOC")
                .rotationEffect(.degrees(-18)).offset(x: -80, y: 2)
            document(0x0D9678, "JPG")
                .rotationEffect(.degrees(17)).offset(x: 75, y: 5)
            document(0xE45155, "PDF")
                .rotationEffect(.degrees(-3)).offset(y: -4).scaleEffect(1.09)
        }.frame(width: 340, height: 200).accessibilityHidden(true)
    }
    private func document(_ hex: Int, _ name: String) -> some View {
        let tint = Color(hex: hex)
        return ZStack(alignment: .topLeading) {
            Path { p in
                p.move(to: CGPoint(x: 0, y: 0)); p.addLine(to: CGPoint(x: 77, y: 0))
                p.addLine(to: CGPoint(x: 102, y: 25)); p.addLine(to: CGPoint(x: 102, y: 133))
                p.addLine(to: CGPoint(x: 0, y: 133)); p.closeSubpath()
            }.fill(LinearGradient(colors: [.white, Color(hex: 0xF8F9FF)], startPoint: .top, endPoint: .bottom))
            Path { p in
                p.move(to: CGPoint(x: 77, y: 0)); p.addLine(to: CGPoint(x: 77, y: 18))
                p.addQuadCurve(to: CGPoint(x: 84, y: 25), control: CGPoint(x: 77, y: 25))
                p.addLine(to: CGPoint(x: 102, y: 25)); p.closeSubpath()
            }.fill(tint.opacity(0.27))
            VStack(alignment: .leading, spacing: 9) {
                Text(name).font(.system(size: 14, weight: .heavy, design: .rounded)).foregroundStyle(.white)
                    .frame(width: 49, height: 25).background(tint.gradient, in: RoundedRectangle(cornerRadius: 6))
                if name == "JPG" {
                    Image(systemName: "photo.fill").font(.system(size: 53)).foregroundStyle(tint.opacity(0.42))
                } else {
                    ForEach(0..<4, id: \.self) { i in
                        Capsule().fill(tint.opacity(i == 0 ? 0.31 : 0.15)).frame(width: [46,72,66,52][i], height: 5)
                    }
                }
            }.padding(.leading, 14).padding(.top, 23)
        }.frame(width: 102, height: 133).clipShape(RoundedRectangle(cornerRadius: 11))
            .shadow(color: Color(hex: 0x2B3468).opacity(0.16), radius: 13, x: 0, y: 9)
            .shadow(color: Color(hex: 0x2B3468).opacity(0.07), radius: 2, x: 0, y: 1)
    }
}

private struct ToolTile: View {
    @EnvironmentObject var desk: Desk
    let tool: Tool
    @LocalState private var hover = false
    let target: Bool
    var body: some View {
        Button { desk.chooseFiles(for: tool) } label: {
            VStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 15).fill(tool.color.opacity(target ? 0.19 : 0.095))
                    Image(systemName: tool.symbol).font(.system(size: 25, weight: .medium))
                        .foregroundStyle(tool.color)
                }.frame(width: 55, height: 54)
                    .overlay(alignment:.topTrailing) {
                        if desk.presets[tool] != nil {
                            Image(systemName:"bolt.circle.fill").font(.system(size:16,weight:.semibold))
                                .symbolRenderingMode(.palette).foregroundStyle(.white,Color.brand)
                                .background(Color.paperBG,in:Circle()).offset(x:5,y:-5)
                        }
                    }
                Text(tool.title).font(.system(size: 13, weight: .medium)).lineLimit(1)
                    .foregroundStyle(target ? Color.linkInk : Color.ink)
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(target ? tool.color.opacity(0.10) : hover ? Color.pale : .clear,
                            in: RoundedRectangle(cornerRadius: 15))
                .overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(target ? tool.color : .clear, lineWidth: 2))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { hover = $0 }
            .help(tool.detail + (desk.presets[tool] != nil ? "\n已记住设置 · 右键可清除" : ""))
            .contextMenu {
                if tool == .codes { Button("生成二维码或条形码…") { desk.codeMaker = true } }
                Button(desk.pinned.contains(tool) ? "取消固定" : "固定到常用") { desk.togglePin(tool) }
                if desk.presets[tool] != nil { Button("清除拖入设置") { desk.clearPreset(tool) } }
            }
            .background(GeometryReader { geo in
                Color.clear.preference(key: TargetFrames.self, value: [tool: geo.frame(in: .named("dashboard"))])
            })
    }
}

struct Home: View {
    @EnvironmentObject var desk: Desk
    @LocalState private var active = false
    @LocalState private var highlighted: Tool?
    @LocalState private var frames = [Tool: CGRect]()
    @LocalState private var groups = [ToolGroup: CGRect]()
    private var target: Bool { active && highlighted == nil }
    private var receiver: HomeDrop {
        HomeDrop(desk: desk, frames: frames, active: $active, highlighted: $highlighted, navigation: groups)
    }
    private var items: [Tool] { desk.group.items(pinned: desk.pinned) }
    private var grid: some View {
        let options = items
        let columns = max(5, (options.count + 1) / 2)
        return VStack(spacing: 4) {
            ForEach(0..<2, id: \.self) { row in
                HStack(spacing: 6) {
                    ForEach(0..<columns, id: \.self) { col in
                        let i = row * columns + col
                        if options.indices.contains(i) {
                            let item = options[i]
                            ToolTile(tool: item, target: highlighted == item).id(item)
                        } else { Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity) }
                    }
                }
            }
        }
    }
    private var categories: some View {
        HStack(spacing: 5) {
            ForEach(ToolGroup.allCases) { group in
                let selected = desk.group == group
                Button { desk.group = group } label: {
                    Text(group.rawValue).fontWeight(selected ? .semibold : .medium)
                        .foregroundStyle(selected ? Color.linkInk : Color.dim)
                        .padding(.horizontal, 13).frame(height: 30)
                        .background(selected ? Color.linkInk.opacity(0.105) : .clear, in: RoundedRectangle(cornerRadius: 8))
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .background(GeometryReader { geo in
                        Color.clear.preference(key: GroupFrames.self, value: [group: geo.frame(in: .named("dashboard"))])
                    })
            }
            Spacer()
            Button { desk.searchPresented = true } label: {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                    Text("搜索")
                    Text("⌘K").font(.caption).foregroundStyle(Color.dim)
                }.foregroundStyle(Color.dim)
            }.buttonStyle(.plain).help("搜索工具 ⌘K")
            Rectangle().fill(Color.line).frame(width: 1, height: 16).padding(.horizontal, 13)
            Toggle("拖入即导出", isOn: $desk.automatic)
                .toggleStyle(.switch).controlSize(.small)
                .help("拖到首页或应用图标可直接另存。访达快捷盘始终先在菜单栏预览。")
        }.font(.system(size: 13, weight: .medium)).padding(.trailing, 6)
    }
    var body: some View {
        GeometryReader { geo in
            let compact = geo.size.height < 615
            let margin = min(62, geo.size.width * 0.05)
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 42, height: 42)
                    Text("File Toolkit").font(.system(size: 22, weight: .bold))
                    Spacer()
                    if !desk.recent.isEmpty {
                        Menu {
                            ForEach(desk.recent, id: \.self) { url in
                                Button(desk.recentTitle(url)) { desk.revealRecent(url) }.help(url.path)
                            }
                            Divider()
                            Button("清空列表") { desk.clearRecent() }
                        } label: {
                            Label("最近导出", systemImage: "clock.arrow.circlepath")
                        }.menuStyle(.borderlessButton).fixedSize().help("在访达中显示本次运行的导出结果")
                        Rectangle().fill(Color.line).frame(width: 1, height: 15).padding(.horizontal, 6)
                    }
                    Button { desk.pasteFiles() } label: {
                        Label("粘贴", systemImage: "doc.on.clipboard")
                    }.buttonStyle(.plain).foregroundStyle(Color.dim).help("粘贴文件或截图  ⌘V")
                    Rectangle().fill(Color.line).frame(width: 1, height: 15).padding(.horizontal, 6)
                    DestinationPicker()
                    Menu {
                        Picker("DOC 和 DOCX 转 PDF", selection:$desk.wordEngine) {
                            Text(MicrosoftWordPDF.installed ? "Microsoft Word · 核对页数" : "Microsoft Word · 未安装")
                                .tag(WordPDFEngine.microsoft).disabled(!MicrosoftWordPDF.installed)
                            Text("LibreOffice · 先预览").tag(WordPDFEngine.libreOffice)
                                .disabled(!WordConverter.hasOffice)
                        }.pickerStyle(.inline)
                        Divider()
                        Text("请仅用 Word 打开来源可信的文档")
                    } label: {
                        Label("Word 排版", systemImage:"doc.text")
                            .foregroundStyle(desk.wordEngine == .microsoft ? Color.linkInk : Color.dim)
                    }.menuStyle(.borderlessButton).fixedSize()
                        .help("DOC 和 DOCX 转 PDF 使用 \(desk.wordEngine.rawValue)，下次导入时生效")
                    Menu {
                        Picker("访达快捷盘", selection: $desk.wheelMode) {
                            ForEach(WheelMode.allCases) { mode in Text(mode.title).tag(mode) }
                        }.pickerStyle(.inline)
                        Divider()
                        Text("直接拖到菜单栏图标，确认后导出")
                        Text("关闭窗口后仍可用 · ⌘Q 退出")
                    } label: {
                        Label("快捷盘", systemImage: "circle.grid.cross")
                            .foregroundStyle(desk.wheelMode == .off ? Color.dim : Color.linkInk)
                    }.menuStyle(.borderlessButton).fixedSize()
                        .help("在访达按住文件半秒再拖，指向工具松开预览。也可选仅按 ⌥ 拖动或关闭。")
                    IconButton("questionmark.circle", "帮助") { desk.help = true }
                }.padding(.bottom, compact ? 12 : 17)
                HStack(spacing: 0) {
                    VStack(alignment: .leading, spacing: compact ? 12 : 18) {
                        Text(target ? "松开文件" : "拖入文件").font(.system(size: 29, weight: .bold))
                            .help("也可直接拖到下方工具 · 支持文件夹")
                        Button { desk.chooseFiles() } label: {
                            HStack(spacing: 9) {
                                Image(systemName: "folder")
                                Text("选择文件")
                                Text("⌘O").font(.system(size: 12)).opacity(0.74).padding(.leading, 4)
                            }
                        }.buttonStyle(FilledButton())
                    }.padding(.leading, 40)
                    Spacer(minLength: 10)
                    PaperFan().scaleEffect(compact ? 0.77 : 0.91).padding(.trailing, 23)
                }.frame(maxWidth: .infinity)
                    .frame(height: min(236, geo.size.height * (desk.quickResult ? 0.265 : 0.322)))
                    .background(target ? Color.linkInk.opacity(0.17) : Color.paper(0xF0F2FE, 0x2A2C43))
                    .clipShape(RoundedRectangle(cornerRadius: 19))
                    .overlay(RoundedRectangle(cornerRadius: 19).strokeBorder(Color.linkInk.opacity(target ? 1 : 0.34),
                             style: StrokeStyle(lineWidth: target ? 2 : 1, dash: [6, 6])))
                    .contentShape(Rectangle())
                if desk.quickResult, let result = desk.result {
                    ResultBar(file: result,receiver:receiver).zIndex(2).background(Color.pale, in: RoundedRectangle(cornerRadius: 12)).padding(.top, 8)
                }
                categories.padding(.top, compact || desk.quickResult ? 10 : 18).padding(.bottom, 7)
                grid
            }.padding(.horizontal, margin).padding(.top, 7).padding(.bottom, compact ? 12 : 22)
                .frame(maxWidth: 1160, maxHeight: 790).frame(maxWidth: .infinity, maxHeight: .infinity)
        }.coordinateSpace(name: "dashboard")
            .onPreferenceChange(TargetFrames.self) { frames = $0 }
            .onPreferenceChange(GroupFrames.self) { groups = $0 }
            .contentShape(Rectangle())
            .onDrop(of: [UTType.fileURL], delegate: receiver)
    }
}
