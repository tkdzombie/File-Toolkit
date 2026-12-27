import SwiftUI

struct MarkControls: View {
    @EnvironmentObject var desk: Desk
    @Binding var value: MarkOptions
    @LocalState private var imageFailed = false
    var body: some View {
        VStack(alignment:.leading,spacing:13) {
            HStack {
                Text("水印").fontWeight(.semibold)
                Spacer()
                Picker("水印类型",selection:$value.mode) {
                    ForEach(MarkOptions.Mode.allCases,id:\.self) { Text($0.rawValue).tag($0) }
                }.labelsHidden().pickerStyle(.segmented).frame(width:122)
            }
            if value.mode == .text {
                TextField("输入水印",text:$value.text).controlSize(.large)
            } else {
                Button {
                    desk.chooseStamp { png in
                        imageFailed = png == nil
                        if let png { value.logo = png }
                    }
                } label: {
                    HStack {
                        if let png = value.logo, let image = NSImage(data:png) {
                            Image(nsImage:image).resizable().scaledToFit().frame(width:56,height:30)
                        }
                        Text(value.logo == nil ? "选择图片…" : "更换图片…")
                    }.frame(maxWidth:.infinity)
                }.controlSize(.large)
                if imageFailed { Text("无法读取图片，请重新选择。").foregroundStyle(.red).font(.callout) }
            }
            if value.hasWatermark {
                Picker("排列",selection:$value.tiled) {
                    Text("居中").tag(false)
                    Text("平铺").tag(true)
                }.labelsHidden().pickerStyle(.segmented)
                HStack {
                    Text("浓度")
                    Slider(value:$value.opacity,in:0.03...1,step:0.01)
                    Text("\(Int((value.opacity*100).rounded()))%").font(.callout).monospacedDigit()
                }
                DisclosureGroup("大小与角度") {
                    VStack(alignment:.leading,spacing:9) {
                        HStack {
                            Text("大小")
                            Slider(value:$value.scale,in:0.4...2,step:0.05)
                            Text("\(Int((value.scale*100).rounded()))%").monospacedDigit()
                        }
                        HStack {
                            Text("角度")
                            Slider(value:$value.angle,in:-90...90,step:5)
                            Text("\(Int(value.angle))°").monospacedDigit()
                        }
                        if value.mode == .text {
                            HStack(spacing:12) {
                                ForEach(NoteColor.allCases,id:\.self) { color in
                                    Button { value.color = color } label: {
                                        Circle().fill(Color(nsColor:color.value)).frame(width:20,height:20)
                                            .overlay(Circle().stroke(value.color == color ? Color.linkInk : .clear,lineWidth:1.5).padding(-3))
                                    }.buttonStyle(.plain).accessibilityLabel(color.rawValue).help(color.rawValue)
                                }
                            }.padding(5)
                        }
                    }.font(.callout).padding(.top,8)
                }
            }
            Divider()
            Toggle("添加页码",isOn:$value.numbered)
            if value.numbered {
                Picker("格式",selection:$value.numberStyle) {
                    ForEach(MarkOptions.NumberStyle.allCases,id:\.self) { Text($0.rawValue).tag($0) }
                }
                Picker("位置",selection:$value.position) {
                    ForEach(MarkOptions.Position.allCases,id:\.self) { Text($0.rawValue).tag($0) }
                }
                HStack {
                    Text("起始")
                    IntegerField("起始号码",value:$value.firstNumber,allowZero:true)
                    Stepper("起始号码",value:$value.firstNumber,in:0...999_999).labelsHidden()
                }
                if let issue=value.numberIssue { Text(issue).font(.caption).foregroundStyle(.orange) }
                TextField("前缀（可选）",text:$value.prefix)
            }
            DisclosureGroup("页眉与页脚") {
                VStack(spacing:9) {
                    TextField("页眉",text:$value.header)
                    TextField("页脚",text:$value.footer)
                }.padding(.top,8)
            }
            if desk.pages.count > 1 || value.skipCover {
                Toggle("跳过封面",isOn:$value.skipCover).help("每份输出保留第一张，不添加水印、页眉、页脚和页码")
            }
        }.textFieldStyle(.roundedBorder)
    }
}
