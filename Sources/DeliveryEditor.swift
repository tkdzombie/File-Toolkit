import SwiftUI

struct DeliveryButton:View {
    @EnvironmentObject var desk:Desk
    private var summary:String {
        let settings = desk.options.delivery
        if !settings.active { return "导出选项" }
        if settings.secure && !desk.options.validPassword { return "请重新输入密码" }
        var list = [String]()
        if settings.style.imageOnly { list.append("扫描版") }
        if settings.style.quality != .original { list.append(settings.style.quality.rawValue) }
        if settings.style.clearProperties { list.append("清属性") }
        if settings.marked { list.append(desk.options.mark.hasWatermark ? "水印":desk.options.mark.numbered ? "页码":"页眉页脚") }
        if settings.secure { list.append("密码") }
        return list.joined(separator:" · ")
    }
    var body:some View {
        let settings = desk.options.delivery
        let needsPassword = settings.secure && !desk.options.validPassword
        Button {
            desk.openDelivery(enabling:needsPassword ? .protect:nil)
        } label: {
            HStack(spacing:6) {
                Image(systemName:"slider.horizontal.3").foregroundStyle(Color.linkInk)
                if !settings.active || needsPassword {
                    Text(summary)
                } else {
                    Text(settings.style.imageOnly ? "扫描版":"PDF")
                    if settings.style.quality != .original { Text(settings.style.quality.rawValue) }
                    if settings.style.clearProperties { Image(systemName:"eraser.fill") }
                    if settings.marked { Image(systemName:desk.options.mark.hasWatermark ? "drop.fill":"number") }
                    if settings.secure { Image(systemName:"lock.fill") }
                }
                Spacer(minLength:0)
                Image(systemName:"chevron.right").font(.caption.weight(.medium))
            }.lineLimit(1).minimumScaleFactor(0.85).font(.callout.weight(.medium))
            .foregroundStyle(settings.active ? Color.linkInk:Color.ink)
            .padding(.horizontal,10).frame(height:30)
            .background(settings.active ? Color.linkInk.opacity(0.1):Color.pale,in:RoundedRectangle(cornerRadius:8))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel("导出选项").accessibilityValue(summary)
            .help(settings.active ? summary:"画质、扫描版、属性、水印、页码和密码")
    }
}

struct DeliveryEditor:View {
    @EnvironmentObject private var desk:Desk
    let draft:DeliveryDraft
    @LocalState private var value:ExportOptions
    @LocalState private var position:Int?
    @LocalState private var enlarged = false
    @LocalState private var original = false
    @FocusState private var passwordFocused:Bool

    init(draft:DeliveryDraft) {
        self.draft = draft
        _value = .init(initialValue:draft.initial)
        _position = .init(initialValue:draft.position)
    }

    private var appearance:some View {
        VStack(alignment:.leading,spacing:12) {
            Picker("输出内容",selection:$value.delivery.style.imageOnly) {
                Text("普通 PDF").tag(false)
                Text("扫描版").tag(true)
            }.pickerStyle(.segmented).labelsHidden()
            if value.delivery.style.imageOnly {
                Text("只保留画面，无法选字或使用链接、书签。")
                    .font(.callout).foregroundStyle(Color.dim).fixedSize(horizontal:false,vertical:true)
            }
            HStack {
                Text("图片质量")
                Spacer()
                Picker("图片质量",selection:$value.delivery.style.quality) {
                    ForEach(PDFImageQuality.allCases,id:\.self) { level in
                        let suffix = value.delivery.style.imageOnly ? " · \(level.edge) px":""
                        Text(level.rawValue+suffix).tag(level)
                    }
                }.labelsHidden().frame(width:153)
                    .help(value.delivery.style.imageOnly ? "每页长边的像素数":"仅优化图片，保留可选文字")
            }
            Toggle("清除作者、标题等属性",isOn:$value.delivery.style.clearProperties)
                .help("仅清除文档属性，正文、批注和图片中的个人信息仍可能保留")
        }
    }
    private var security:some View {
        VStack(alignment:.leading,spacing:9) {
            Toggle("打开密码",isOn:$value.delivery.secure).fontWeight(.medium)
                .onChange(of:value.delivery.secure) { _,enabled in
                    if !enabled { value.password = ""; value.confirmation = "" }
                }
            if value.delivery.secure {
                SecureField("输入密码",text:$value.password).focused($passwordFocused)
                SecureField("再次输入",text:$value.confirmation)
                Text("请妥善保管，忘记后无法找回。").font(.callout).foregroundStyle(Color.dim)
            }
        }.textFieldStyle(.roundedBorder)
    }
    private var marks:some View {
        VStack(alignment:.leading,spacing:12) {
            Toggle("水印与页码",isOn:$value.delivery.marked).fontWeight(.medium)
            if value.delivery.marked { MarkControls(value:$value.mark) }
        }
    }
    private func proof(_ page:PagedPreview) -> some View {
        var request = page.request
        let altered = request.mark != nil || value.delivery.style.imageOnly || value.delivery.style.quality != .original
        if original && altered {
            request.mark = nil
            request.delivery = DeliveryRendering(quality:.original,imageOnly:false,visibleOnly:request.delivery?.visibleOnly == true)
        }
        return VStack(spacing:2) {
            PreviewImage(session: desk.previews, request:request) { image in
                GeometryReader { geometry in
                    let size = geometry.size
                    let scale = min((size.width-40)/image.size.width,(size.height-40)/image.size.height)
                    let width = max(1,image.size.width*scale*(enlarged ? 3.5:1))
                    ScrollView([.horizontal,.vertical]) {
                        Image(nsImage:image).resizable().interpolation(.high).scaledToFit().frame(width:width)
                            .shadow(color:.black.opacity(0.14),radius:7,y:2)
                            .padding(20).frame(minWidth:size.width,minHeight:size.height)
                            .onTapGesture(count:2) { enlarged.toggle() }
                    }.defaultScrollAnchor(.center)
                }
            }.frame(maxWidth:.infinity,maxHeight:.infinity)
            HStack(spacing:5) {
                IconButton("chevron.left","上一页") { position = page.number-1 }.disabled(page.number == 0)
                Text("\(page.number + 1) / \(page.total)").monospacedDigit()
                    .padding(.horizontal,6).foregroundStyle(Color.dim)
                IconButton("chevron.right","下一页") { position = page.number+1 }.disabled(page.number+1 >= page.total)
                Spacer()
                if altered {
                    Picker("对比",selection:$original) {
                        Text("原稿").tag(true)
                        Text("效果").tag(false)
                    }.pickerStyle(.segmented).labelsHidden().frame(width:116)
                }
                IconButton(enlarged ? "arrow.down.right.and.arrow.up.left":"plus.magnifyingglass",
                           enlarged ? "适合窗口":"放大查看") { enlarged.toggle() }
            }.padding(.horizontal,14).padding(.bottom,10)
        }.onChange(of:value.delivery.style) { _,_ in original = false }
            .onChange(of:value.mark) { _,_ in original = false }
            .onChange(of:value.delivery.marked) { _,_ in original = false }
            .background(Color.deskBG)
    }

    private func confirm(_ export:Bool) {
        desk.window?.attachedSheet?.makeFirstResponder(nil)
        desk.finishDelivery(draft.id,value:value,export:export)
    }
    var body:some View {
        let job = draft.proof(value)
        let page = job.deliveryPreview(focus:draft.focus,position:position)
        let issue = page == nil ? "请检查导出范围。":job.deliveryIssue
        VStack(spacing:0) {
            HStack {
                Label("导出选项",systemImage:"slider.horizontal.3").font(.headline)
                Spacer()
                Button("恢复默认") {
                    value.delivery = PDFDelivery()
                    value.mark = MarkOptions()
                    value.password = ""
                    value.confirmation = ""
                }.buttonStyle(.plain).foregroundStyle(Color.linkInk)
            }.padding(.horizontal,20).frame(height:48)
            Divider()
            HStack(spacing:0) {
                if let page { proof(page) }
                else { Text("预览不可用").foregroundStyle(Color.dim).frame(maxWidth:.infinity,maxHeight:.infinity) }
                Divider()
                ScrollViewReader { reader in
                    ScrollView {
                        VStack(alignment:.leading,spacing:0) {
                            appearance.padding(.bottom,16)
                            Divider()
                            security.padding(.vertical,16).id(Tool.protect)
                            Divider()
                            marks.padding(.top,16).id(Tool.mark)
                        }.padding(20).frame(maxWidth:.infinity,alignment:.leading)
                    }
                    .onAppear {
                        if let section = draft.shortcut {
                            reader.scrollTo(section,anchor:.top)
                            if section == .protect { passwordFocused = true }
                        }
                    }
                    .onChange(of:value.delivery.marked) { _,enabled in
                        if enabled { withAnimation { reader.scrollTo(Tool.mark,anchor:.top) } }
                    }
                }.frame(width:292)
            }
            Divider()
            HStack(spacing:9) {
                if let issue {
                    Text(issue).font(.callout).foregroundStyle(.red).lineLimit(2)
                } else {
                    let count = job.groups.count
                    Text("\(count) 份 · \(page?.total ?? 0) 页").foregroundStyle(Color.dim).monospacedDigit()
                }
                Spacer(minLength:3)
                Button("取消") { desk.deliveryDraft = nil }.keyboardShortcut(.cancelAction)
                Button("应用") { confirm(false) }.disabled(issue != nil)
                Button("导出 PDF") { confirm(true) }.buttonStyle(FilledButton(height:32))
                    .keyboardShortcut(.defaultAction).disabled(issue != nil)
            }.controlSize(.large).padding(.horizontal,20).frame(height:60)
        }.frame(width:722,height:478).background(Color.paperBG).foregroundStyle(Color.ink).tint(Color.linkInk)
    }
}
