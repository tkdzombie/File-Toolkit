import SwiftUI

struct IllustrationEditor:View {
    @EnvironmentObject private var desk:Desk
    let draft:PictureDraft
    private var settings:Binding<PictureEdit> {
        Binding(get:{ desk.editPicture?.edit ?? draft.edit },set:{ new in
            guard desk.editPicture?.id == draft.id, desk.busy == nil else { return }
            desk.editPicture?.edit = new
        })
    }
    var body:some View {
        let edit = settings.wrappedValue
        let rect = try? edit.pixels(in:draft.pixels)
        VStack(spacing:0) {
            HStack(spacing:12) {
                Text("编辑插图").font(.headline)
                if let rect {
                    Text("\(Int(rect.width)) × \(Int(rect.height)) px")
                        .font(.callout).monospacedDigit().foregroundStyle(Color.dim)
                }
                Spacer()
                Button("重置") { settings.wrappedValue = PictureEdit() }.disabled(edit == PictureEdit())
            }.padding(16).disabled(desk.busy != nil)
            Divider()
            CropCanvas(image:draft.preview,crop:settings.crop,picture:edit)
                .padding(10).frame(height:316).background(Color.deskBG)
                .allowsHitTesting(desk.busy == nil)
            Divider()
            HStack(spacing:12) {
                Toggle(isOn:settings.flipX) { Label("水平翻转",systemImage:"arrow.left.and.right") }
                Toggle(isOn:settings.flipY) { Label("上下翻转",systemImage:"arrow.up.and.down") }
                Spacer()
                Text("不透明度")
                Slider(value:settings.opacity,in:0.05...1,step:0.01).frame(width:160).accessibilityLabel("不透明度")
                Text("\(Int((edit.opacity*100).rounded()))%").monospacedDigit().frame(width:42,alignment:.trailing)
            }.padding(16).toggleStyle(.button).disabled(desk.busy != nil)
            if let issue = desk.editPicture?.issue {
                Text(issue).font(.callout).foregroundStyle(.red).frame(maxWidth:.infinity,alignment:.leading)
                    .padding(.horizontal,16).lineLimit(2)
            }
            HStack {
                Button {
                    desk.copyIllustration()
                } label: {
                    Label(desk.editPicture?.copied == true ? "已复制":"复制图片",
                          systemImage:desk.editPicture?.copied == true ? "checkmark":"doc.on.doc")
                }.disabled(desk.busy != nil || rect == nil)
                    .help("⌘C 只拷贝调整后的插图，可能包含被页面上其他对象挡住的部分")
                DraftActions(valid:edit != PictureEdit() && rect != nil,paragraph:false) {
                    desk.submitIllustration(draft,edit:edit)
                }
            }.controlSize(.large).padding(16).padding(.top,-6)
        }.frame(width:610)
            .onChange(of:edit) { _,_ in
                if desk.editPicture?.copied == true { desk.editPicture?.copied = false }
                if desk.editPicture?.issue != nil { desk.editPicture?.issue = nil }
            }.interactiveDismissDisabled(desk.busy != nil)
    }
}
