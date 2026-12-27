import SwiftUI

struct CardControls: View {
    @Binding var options: CardOptions
    var body: some View {
        VStack(alignment:.leading,spacing:10) {
            Text("成品尺寸").fontWeight(.semibold)
            Picker("成品尺寸",selection:$options.template) {
                ForEach(PhotoTemplate.allCases,id:\.self) { kind in
                    Text(kind.rawValue).tag(kind)
                }
            }.labelsHidden()
            let size = options.template.millimeters
            Text("\(size.width.formatted()) × \(size.height.formatted()) mm").foregroundStyle(Color.dim).monospacedDigit()
        }
        if options.template == .card {
            Text("依次放入正反面，每两张排在一页 A4。").font(.callout).foregroundStyle(Color.dim)
            Toggle("自动校正边缘",isOn:$options.straighten)
        } else {
            Picker("纸张",selection:$options.stock) {
                ForEach(PrintStock.allCases,id:\.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented).labelsHidden()
            Stepper("每张印 \(options.copies) 份",value:$options.copies,in:1...60)
            Picker("换底色",selection:$options.replaceBackground) {
                Text("原图").tag(nil as Background?)
                ForEach([Background.white,.blue,.red],id:\.self) { Text($0.rawValue).tag(Optional($0)) }
            }
        }
        Toggle("裁切标记",isOn:$options.marks)
        Text("打印时选“实际大小”或 100%。").font(.caption).foregroundStyle(Color.dim)
    }
}

struct Checkerboard: View {
    var body: some View {
        Canvas { context, size in
            let side: CGFloat = max(9, max(size.width,size.height)/180)
            context.fill(Path(CGRect(origin:.zero,size:size)),with:.color(.white))
            var checks = Path()
            for row in 0...Int(size.height/side) {
                for col in stride(from:row%2,through:Int(size.width/side),by:2) {
                    checks.addRect(CGRect(x:CGFloat(col)*side,y:CGFloat(row)*side,width:side,height:side))
                }
            }
            context.fill(checks,with:.color(Color(white:0.9)))
        }.allowsHitTesting(false)
    }
}

struct PhotoControls: View {
    @Binding var options: PhotoOptions
    private func value(_ label: String, _ binding: Binding<Int>, units: String) -> some View {
        HStack(spacing: 5) {
            Text(label)
            Spacer(minLength:2)
            IntegerField(label,value:binding)
                .labelsHidden().textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing).frame(width:74)
            Text(units).foregroundStyle(Color.dim).frame(width:24,alignment:.trailing)
        }
    }
    var body: some View {
        VStack(alignment:.leading,spacing:10) {
            Text("格式").fontWeight(.semibold)
            Picker("格式",selection:$options.codec) {
                ForEach(PhotoCodec.allCases,id:\.self) { Text($0.rawValue).tag($0) }
            }.labelsHidden().pickerStyle(.segmented)
            .onChange(of:options.codec) { _,codec in
                if codec != .jpg && !(0...1_000_000).contains(options.limitKB) { options.limitKB=0 }
            }
        }
        VStack(alignment:.leading,spacing:10) {
            HStack {
                Text("尺寸").fontWeight(.semibold)
                Spacer()
                Menu("预设") {
                    Button("最长 1080 px") { options.mode = .limit; options.width = 1080 }
                    Button("最长 1920 px") { options.mode = .limit; options.width = 1920 }
                    Button("最长 3840 px") { options.mode = .limit; options.width = 3840 }
                    Divider()
                    Button("正方形 · 1080") { fixed(1080,1080) }
                    Button("横屏 · 1920 × 1080") { fixed(1920,1080) }
                    Button("一寸 · 295 × 413") { fixed(295,413); options.dpi = 300 }
                    Button("二寸 · 413 × 579") { fixed(413,579); options.dpi = 300 }
                }.menuStyle(.borderlessButton).fixedSize()
            }
            Picker("适配",selection:$options.mode) {
                ForEach(PhotoSizing.allCases,id:\.self) { Text($0.rawValue).tag($0) }
            }.labelsHidden()
            value(options.mode == .limit ? "长边上限" : "宽度", $options.width,units:"px")
            if options.mode != .limit { value("高度",$options.height,units:"px") }
            if !(1...12000).contains(options.width) || (options.mode != .limit && !(1...12000).contains(options.height)) {
                Text("请输入 1 到 12000 像素").font(.caption).foregroundStyle(.orange)
            }
            if options.codec != .heic {
                HStack {
                    Text("分辨率")
                    Spacer()
                    Picker("分辨率",selection:$options.dpi) {
                        ForEach([72,96,144,200,300,600],id:\.self) { Text("\($0) dpi").tag($0) }
                    }.labelsHidden().frame(width:110)
                }
            }
        }
        if !options.codec.alpha {
            VStack(alignment:.leading,spacing:8) {
                Text("质量  \(Int((options.quality*100).rounded()))%").fontWeight(.semibold)
                Slider(value:$options.quality,in:0.18...1,step:0.01).accessibilityLabel("图片质量")
            }
        }
        if options.codec == .jpg {
            VStack(alignment:.leading,spacing:10) {
                Toggle("限制体积",isOn:Binding(get:{ options.limitKB != 0 },set:{ options.limitKB = $0 ? 200 : 0 }))
                if options.limitKB != 0 {
                    value("每张上限",$options.limitKB,units:"KB")
                    if !(1...1_000_000).contains(options.limitKB) {
                        Text("请输入 1 到 1000000 KB").font(.caption).foregroundStyle(.orange)
                    } else if options.mode == .limit {
                        Text("必要时会缩小像素尺寸。").font(.caption).foregroundStyle(Color.dim)
                    }
                }
            }
        }
    }
    private func fixed(_ width:Int,_ height:Int) {
        options.mode = .cover
        options.width = width
        options.height = height
    }
}
