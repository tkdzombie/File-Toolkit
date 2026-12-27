import SwiftUI

struct MaskBrush {
    enum Kind: String, CaseIterable { case view = "查看", erase = "擦除", keep = "保留" }
    var tool = Kind.view
    var width: CGFloat = 0.055
    var original = false
}
struct CutoutControls: View {
    @EnvironmentObject var desk: Desk
    let page: Sheet
    var body: some View {
        VStack(alignment:.leading, spacing:10) {
            Text("保留内容").fontWeight(.semibold)
            Picker("抠图",selection:$desk.options.cutout.mode) {
                ForEach(MaskMode.allCases,id:\.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented).labelsHidden()
                .onChange(of:desk.options.cutout.mode) { _,mode in
                    desk.maskBrush.original = false
                    desk.maskBrush.tool = mode == .manual ? .erase : .view
                }
            if desk.options.cutout.mode == .paper {
                Slider(value:$desk.options.cutout.tolerance,in:0.01...0.58,step:0.01)
                    .accessibilityLabel("去白底强度").help("向右拖动以去除浅色纸张和阴影")
            }
        }
        VStack(alignment:.leading,spacing:10) {
            Text("背景").fontWeight(.semibold)
            HStack(spacing:12) {
                ForEach(Background.allCases,id:\.self) { style in
                    Button {
                        desk.options.cutout.background = style
                        desk.maskBrush.original = false
                    } label: {
                        ZStack {
                            if style == .clear { Checkerboard() } else { Color(nsColor:style.color) }
                        }.frame(width:32,height:32).clipShape(Circle())
                            .overlay(Circle().stroke(Color.line,lineWidth:1))
                            .overlay(Circle().stroke(desk.options.cutout.background == style ? Color.linkInk : Color.clear,lineWidth:2).padding(-3))
                            .padding(2)
                    }.buttonStyle(.plain).help(style.rawValue).accessibilityLabel(style.rawValue)
                }
            }
        }
        VStack(alignment:.leading,spacing:11) {
            HStack {
                Text("修整").fontWeight(.semibold)
                Spacer()
                Button("重置笔迹") { desk.paintMask(nil,on:page.id) }.disabled(page.maskEdits.isEmpty)
            }
            Picker("画笔",selection:$desk.maskBrush.tool) {
                ForEach(MaskBrush.Kind.allCases,id:\.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented).labelsHidden()
            if desk.maskBrush.tool != .view {
                Slider(value:$desk.maskBrush.width,in:0.005...0.24).accessibilityLabel("笔刷大小")
            }
            Toggle("显示原图",isOn:$desk.maskBrush.original)
        }
    }
}

struct MaskCanvas: View {
    @EnvironmentObject var desk: Desk
    let page: Sheet
    @LocalState private var points: [CGPoint] = []
    @LocalState private var cursor: CGPoint?
    var body: some View {
        GeometryReader { area in
            let w = max(1,area.size.width), h = max(1,area.size.height)
            let keep = desk.maskBrush.tool == .keep
            let ink: Color = keep ? .green : .red
            let diameter = min(w,h)*desk.maskBrush.width
            ZStack {
                Color.clear
                if let cursor {
                    Circle().stroke(.white,lineWidth:3).overlay(Circle().stroke(ink,lineWidth:1.5))
                        .frame(width:diameter,height:diameter).position(cursor)
                }
                Path { path in path.addLines(points) }
                    .stroke(ink.opacity(0.52),style:StrokeStyle(lineWidth:diameter,lineCap:.round,lineJoin:.round))
            }.contentShape(Rectangle())
                .onContinuousHover { event in
                    switch event { case .active(let p): cursor = p; case .ended: cursor = nil }
                }
                .gesture(DragGesture(minimumDistance:0)
                    .onChanged { gesture in
                        cursor = gesture.location
                        points.append(gesture.location)
                    }.onEnded { _ in
                        let values = points.map { CGPoint(x:$0.x/w,y:$0.y/h) }
                        desk.paintMask(MaskStroke(keep:keep,width:desk.maskBrush.width,points:values),on:page.id)
                        points = []
                        desk.maskBrush.original = false
                    })
        }
    }
}
