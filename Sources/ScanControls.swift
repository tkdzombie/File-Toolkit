import SwiftUI

struct ScanControls: View {
    @EnvironmentObject var desk: Desk
    let page: Sheet
    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            Picker("查看", selection: $desk.adjustingScan) {
                Text("效果").tag(false)
                Text("调边").tag(true)
            }.pickerStyle(.segmented).labelsHidden()
            HStack {
                Button("自动找边") {
                    desk.options.scan.automatic = true
                    desk.setQuad(nil, on:page.id)
                }
                Spacer()
                Button("保留整页") { desk.setQuad(.full,on:page.id) }
            }
            if desk.adjustingScan {
                Text("拖动四角，切回“效果”查看。").font(.caption).foregroundStyle(Color.dim)
            }
        }
        VStack(alignment:.leading,spacing:10) {
            Text("滤镜").fontWeight(.semibold)
            Picker("滤镜", selection:$desk.options.scan.style) {
                ForEach(ScanStyle.allCases,id:\.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented).labelsHidden().onChange(of: desk.options.scan.style) { _,_ in desk.adjustingScan = false }
            if desk.options.scan.style != .original {
                Slider(value:$desk.options.scan.strength,in:0...1,step:0.02)
                    .disabled(desk.adjustingScan).accessibilityLabel("增强强度")
            }
        }
        VStack(alignment:.leading,spacing:12) {
            Toggle("适合 A4",isOn:$desk.options.scan.a4)
            Toggle("可搜索 PDF",isOn:$desk.options.scan.searchable)
            if desk.pages.count > 1 {
                Toggle("逐页自动找边",isOn:$desk.options.scan.automatic).help("保留手动调整过的页面")
            }
        }
    }
}

struct ScanCorners: View {
    @EnvironmentObject var desk: Desk
    let page: Sheet
    @LocalState private var detected: ScanQuad?
    @LocalState private var dragging: ScanQuad?
    private struct Identity: Equatable {
        let turns: Int
        let crop: CGRect
        let automatic: Bool
        let notes: [PageNote]
    }
    var body: some View {
        let key = Identity(turns: page.turns, crop: page.crop, automatic: desk.options.scan.automatic, notes: page.notes)
        GeometryReader { geo in
            if let quad = dragging ?? page.quad ?? detected {
                let points = quad.points.map { CGPoint(x:$0.x*geo.size.width,y:$0.y*geo.size.height) }
                ZStack {
                    Path { path in
                        path.addRect(CGRect(origin:.zero,size:geo.size))
                        path.addLines(points)
                        path.closeSubpath()
                    }.fill(.black.opacity(0.52),style:FillStyle(eoFill:true))
                    Path { path in
                        path.addLines(points)
                        path.closeSubpath()
                    }.stroke(Color.brand,lineWidth:2)
                    ForEach(0..<4,id:\.self) { index in
                        Circle().fill(.white)
                            .overlay(Circle().stroke(Color.brand,lineWidth:2.5))
                            .shadow(color:.black.opacity(0.18),radius:3,y:1)
                            .frame(width:16,height:16).frame(width:38,height:38).contentShape(Rectangle())
                            .position(points[index])
                            .accessibilityLabel(["左上角","右上角","右下角","左下角"][index])
                            .gesture(DragGesture(minimumDistance:1,coordinateSpace:.named("scanPage"))
                                .onChanged { gesture in
                                    let point = CGPoint(x:gesture.location.x/max(1,geo.size.width),
                                                        y:gesture.location.y/max(1,geo.size.height))
                                    dragging = quad.moving(index,to:point)
                                }.onEnded { _ in
                                    if let dragging { desk.setQuad(dragging,on:page.id) }
                                    dragging = nil
                                })
                    }
                }.coordinateSpace(name:"scanPage")
            } else { ProgressView().frame(maxWidth:.infinity,maxHeight:.infinity) }
        }.task(id:key) {
            dragging = nil
            detected = nil
            if !key.automatic { detected = .full; return }
            let sheet = page
            let result = await Task.detached(priority:.userInitiated) { try? ScanEngine.detect(sheet) }.value
            if !Task.isCancelled { detected = result ?? .full }
        }
    }
}
