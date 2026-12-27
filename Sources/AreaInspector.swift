import SwiftUI

struct AreaInspector:View {
    @EnvironmentObject private var desk:Desk
    @LocalState private var force = false
    let page:Sheet

    var body:some View {
        VStack(spacing:0) {
            ScrollView {
                VStack(alignment:.leading,spacing:16) {
                    HStack(spacing:6) {
                        Text("框选提取").fontWeight(.semibold)
                        Spacer()
                        Button("重置") { desk.area = Sheet.full }
                            .buttonStyle(.link).disabled(desk.area == Sheet.full)
                        IconButton("xmark","退出框选 ⇧⌘A") { desk.toggleArea() }
                    }
                    Button { desk.copyArea() } label: {
                        Label("拷贝图片  ⌘C",systemImage:"doc.on.doc").frame(maxWidth:.infinity)
                    }
                    Button { desk.recognizeArea(table:false,forceOCR:force) } label: {
                        Label("提取文字…",systemImage:"text.viewfinder").frame(maxWidth:.infinity)
                    }
                    if !page.isPicture && page.notes.isEmpty {
                        Toggle("强制 OCR",isOn:$force).controlSize(.regular)
                            .help("文字层乱码或扫描不完整时，按选区图像重新识别")
                    }
                    if TableVision.available {
                        Button { desk.recognizeArea(table:true,forceOCR:force) } label: {
                            Label("提取表格…",systemImage:"tablecells").frame(maxWidth:.infinity)
                        }
                    }
                    Text(desk.area == Sheet.full ? "拖动框选，默认整页。" : "按住 ⌥ 拖动可重新框选。")
                        .font(.caption).foregroundStyle(Color.dim)
                }.frame(maxWidth:.infinity,alignment:.leading).controlSize(.large).padding(18)
            }
            Divider()
            VStack(spacing:12) {
                HStack {
                    DestinationPicker()
                    Spacer()
                    Text("PNG").font(.callout).foregroundStyle(Color.dim)
                }
                HStack(spacing:6) {
                    Button { desk.quickSave() } label: {
                        Text("保存选区图片").frame(maxWidth:.infinity)
                    }.buttonStyle(FilledButton()).help("另存为 PNG ⌘S")
                    IconButton("square.and.arrow.up","另存为 ⇧⌘S") { desk.chooseOutput() }
                }
            }.padding(16)
        }.frame(width:235)
    }
}
