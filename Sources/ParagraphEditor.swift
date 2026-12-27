import SwiftUI

struct DraftActions:View {
    @EnvironmentObject var desk:Desk
    let valid:Bool
    let paragraph:Bool
    let submit:()->Void
    var body:some View {
        HStack(spacing:10) {
            Spacer(minLength:0)
            if let message = desk.busy {
                ProgressView().controlSize(.small)
                Text(message).font(.callout)
                Button("停止") { desk.cancel() }.disabled(!desk.canCancel).keyboardShortcut(.cancelAction)
            } else {
                Button("取消") { desk.editText = nil }.keyboardShortcut(.cancelAction)
                if paragraph {
                    Button("应用",action:submit).buttonStyle(.borderedProminent)
                        .keyboardShortcut(.return,modifiers:.command).disabled(!valid).help("应用 ⌘↩")
                } else {
                    Button("应用",action:submit).disabled(!valid).keyboardShortcut(.defaultAction)
                }
            }
        }.controlSize(.large)
    }
}

private extension ParagraphAlignment {
    var symbol:String {
        switch self {
        case .left: return "text.alignleft"
        case .center: return "text.aligncenter"
        case .right: return "text.alignright"
        case .justified: return "text.justify"
        }
    }
}

struct ParagraphEditor:View {
    @EnvironmentObject private var desk:Desk
    let draft:TextDraft
    let region:ParagraphRegion
    @LocalState private var edit:ParagraphEdit
    @LocalState private var proof:ParagraphPlan?
    @LocalState private var checked:ParagraphEdit?
    @LocalState private var issue:String?

    init(draft:TextDraft,region:ParagraphRegion) {
        self.draft = draft
        self.region = region
        _edit = .init(initialValue:ParagraphEdit(region))
    }

    private var fontSizeMenu:some View {
        let label = edit.pointSize.map { PaperMeasure.number($0) + " pt" } ?? "自动字号"
        return Menu {
            Button("自动字号") { edit.pointSize = nil }
            Button("原字号 · " + PaperMeasure.number(region.item.pointSize) + " pt") { edit.pointSize = region.item.pointSize }
            Divider()
            ForEach([6,7.5,8,9,10,10.5,11,12,14,15,16,18,20,22,24,26,28,32,36,40,48,56,64,72],id:\.self) { n in
                Button(PaperMeasure.number(CGFloat(n)) + " pt") { edit.pointSize = CGFloat(n) }
            }
        } label:{ Text(label) }.frame(width:96)
    }
    private var controls:some View {
        VStack(spacing:10) {
            HStack(spacing:9) {
                Picker("字体",selection:$edit.family) {
                    ForEach(ParagraphEdit.Family.allCases,id:\.self) { Text($0.rawValue).tag($0) }
                }.labelsHidden().frame(width:90)
                fontSizeMenu
                Toggle(isOn:$edit.bold) { Image(systemName:"bold") }.toggleStyle(.button)
                    .help("加粗").accessibilityLabel("加粗")
                Picker("对齐",selection:$edit.alignment) {
                    ForEach(ParagraphAlignment.allCases,id:\.self) { option in
                        Image(systemName:option.symbol).help(option.rawValue).accessibilityLabel(option.rawValue).tag(option)
                    }
                }.labelsHidden().pickerStyle(.segmented)
                Spacer(minLength:1)
                Picker("文字颜色",selection:$edit.ink) {
                    ForEach(EditableContent.Ink.allCases,id:\.self) { ink in
                        Text(ink.rawValue).tag(ink)
                    }
                }.labelsHidden().pickerStyle(.segmented)
            }
            HStack(spacing:22) {
                Picker("行距",selection:$edit.spacing) {
                    let prior = ParagraphEdit(region).spacing
                    Text("原行距").tag(prior)
                    ForEach([1.0,1.15,1.25,1.5,1.75,2.0,2.5,3.0].filter({abs($0-Double(prior))>0.001}),id:\.self) { n in
                        Text(PaperMeasure.number(CGFloat(n)) + " 倍").tag(CGFloat(n))
                    }
                }
                Picker("字距",selection:$edit.tracking) {
                    Text("标准").tag(CGFloat(0))
                    Text("稍宽").tag(CGFloat(0.05))
                    Text("加宽").tag(CGFloat(0.15))
                }
                Picker("首行",selection:$edit.indent) {
                    let initial = region.indent
                    if ![0,1,2,3,4].contains(initial) { Text("原缩进").tag(initial) }
                    ForEach(0...4,id:\.self) { n in
                        Text(n == 0 ? "不缩进":"缩进 \(n) 字").tag(CGFloat(n))
                    }
                }
            }
        }
    }

    private var preview:some View {
        GeometryReader { geometry in
            if let proof, checked == edit {
                let box = region.frame
                let scale = max(0.01,min((geometry.size.width-30)/box.width,24/proof.points,
                                        max(14/proof.points,(geometry.size.height-24)/box.height)))
                ScrollView(.vertical) {
                    Canvas { context,size in
                        context.withCGContext { ctx in
                            ctx.translateBy(x:(size.width-box.width*scale)/2-box.minX*scale,
                                            y:(size.height-box.height*scale)/2+box.maxY*scale)
                            ctx.scaleBy(x:scale,y:-scale)
                            proof.draw(in:ctx)
                        }
                    }.frame(width:geometry.size.width,height:max(geometry.size.height,box.height*scale+24))
                }.accessibilityElement().accessibilityLabel("预览，\(proof.lines.count) 行")
            } else if let issue {
                Text(issue).foregroundStyle(Color(hex:0xAC4823)).frame(maxWidth:.infinity,maxHeight:.infinity)
            } else {
                ProgressView().controlSize(.small).frame(maxWidth:.infinity,maxHeight:.infinity)
            }
        }.frame(height:145).background(.white,in:RoundedRectangle(cornerRadius:8))
            .overlay(RoundedRectangle(cornerRadius:8).stroke(Color.line))
    }
    var body:some View {
        VStack(spacing:13) {
            Group {
                HStack {
                    Text(region.span.boxes.count == 1 ? "文字排版":"编辑段落").font(.headline)
                    Text("第 \(desk.index+1) 页").foregroundStyle(Color.dim)
                    Spacer()
                    Button("恢复原文") { edit = ParagraphEdit(region) }.disabled(edit == ParagraphEdit(region))
                }
                ProofText(value:$edit.text,flowing:true)
                    .frame(height:101).background(Color.pale,in:RoundedRectangle(cornerRadius:8))
                    .overlay(RoundedRectangle(cornerRadius:8).stroke(Color.line))
                controls
                HStack {
                    Text("排版预览").fontWeight(.medium)
                    Spacer()
                    if let proof, checked == edit {
                        Text(proof.fontName+" · "+PaperMeasure.number(proof.points)+" pt · \(proof.lines.count) 行")
                            .foregroundStyle(Color.dim).lineLimit(1)
                    }
                }.font(.callout)
                preview
            }.disabled(desk.busy != nil)
            HStack(spacing:10) {
                if let issue = desk.editText?.issue, desk.busy == nil {
                    Text(issue).font(.callout).foregroundStyle(.red).lineLimit(2).fixedSize(horizontal:false,vertical:true)
                }
                DraftActions(valid:proof != nil && checked == edit && edit != ParagraphEdit(region),paragraph:true) {
                    desk.submitParagraph(draft,edit:edit)
                }
            }.frame(height:36)
        }.padding(20).frame(width:622)
            .interactiveDismissDisabled(desk.busy != nil)
            .task(id:edit) {
                let value = edit
                if desk.editText?.issue != nil { desk.editText?.issue = nil }
                issue = nil
                let target = region
                do {
                    if checked != nil { try await Task.sleep(for:.milliseconds(80)) }
                    let worker = Task.detached(priority:.userInitiated) { try ParagraphPlan(region:target,edit:value) }
                    let plan = try await withTaskCancellationHandler(operation:{ try await worker.value },onCancel:{ worker.cancel() })
                    guard !Task.isCancelled, value == edit else { return }
                    proof = plan
                    checked = value
                } catch is CancellationError {}
                catch {
                    guard !Task.isCancelled, value == edit else { return }
                    issue = error.localizedDescription
                    proof = nil
                    checked = value
                }
            }
    }
}
