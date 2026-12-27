import SwiftUI

/// Decode only visible thumbnails. A serial actor bounds parallel bitmap
/// allocations as the user scrolls through a document full of large photos.
private actor GalleryRenderer {
    private let cache=NSCache<NSURL,CGImage>()
    init() { cache.totalCostLimit=36*1024*1024 }
    func image(_ picture:MediaCollection.Picture,large:Bool) throws -> CGImage {
        try Task.checkCancellation()
        if !large,let cached=cache.object(forKey:picture.url as NSURL) { return cached }
        let result=try picture.thumbnail(edge:large ? 2160 : 440)
        if !large { cache.setObject(result,forKey:picture.url as NSURL,cost:result.bytesPerRow*result.height) }
        return result
    }
}

private struct GalleryImage:View {
    let picture:MediaCollection.Picture
    let renderer:GalleryRenderer
    var large=false
    @LocalState private var bitmap:CGImage?
    @LocalState private var failed=false
    var body:some View {
        ZStack {
            if let bitmap {
                Image(decorative:bitmap,scale:1).resizable().interpolation(.high).scaledToFit()
            } else if failed {
                Label("无法预览",systemImage:"photo.badge.exclamationmark").foregroundStyle(Color.dim)
            } else { ProgressView().controlSize(.small) }
        }.frame(maxWidth:.infinity,maxHeight:.infinity)
        .task(id:picture.url) {
            bitmap=nil
            failed=false
            do {
                let result=try await renderer.image(picture,large:large)
                if !Task.isCancelled { bitmap=result }
            } catch is CancellationError { return }
            catch { if !Task.isCancelled { failed=true } }
        }.onDisappear { bitmap=nil }
    }
}

private struct GalleryTile:View {
    let picture:MediaCollection.Picture
    let renderer:GalleryRenderer
    let chosen:Bool
    let toggle:()->Void
    let enlarge:()->Void

    var body:some View {
        ZStack(alignment:.topTrailing) {
            Button(action:toggle) {
                VStack(alignment:.leading,spacing:6) {
                    GalleryImage(picture:picture,renderer:renderer)
                        .padding(5).frame(height:121)
                        .background(Color.pale,in:RoundedRectangle(cornerRadius:6))
                        .overlay(alignment:.topLeading) {
                            Image(systemName:chosen ? "checkmark.circle.fill":"circle")
                                .font(.system(size:20,weight:.medium))
                                .foregroundStyle(chosen ? Color.brand : Color.gray)
                                .background(Color.white,in:Circle()).padding(5)
                        }
                    Text(picture.detail).truncationMode(.middle)
                        .font(.system(size:12,weight:.medium))
                    HStack(spacing:4) {
                        Text(picture.pixels).monospacedDigit()
                        Spacer(minLength:2)
                        Text(picture.format)
                    }.font(.system(size:11)).foregroundStyle(Color.dim)
                }.lineLimit(1).padding(9)
                .background(Color.paperBG,in:RoundedRectangle(cornerRadius:11))
                .overlay(RoundedRectangle(cornerRadius:11).strokeBorder(chosen ? Color.brand : Color.line,
                                                                         lineWidth:chosen ? 1.6 : 1))
                .contentShape(Rectangle())
            }.buttonStyle(.plain)
            .accessibilityLabel("图片 \(picture.id+1)，\(picture.detail)，\(picture.pixels)，\(picture.format)")
            .accessibilityValue(chosen ? "已选":"未选")
            .accessibilityAddTraits(chosen ? [.isSelected] : [])
            .help(picture.detail)
            Button(action:enlarge) {
                Image(systemName:"arrow.up.left.and.arrow.down.right")
                    .font(.system(size:11,weight:.semibold)).frame(width:24,height:24)
                    .background(.regularMaterial,in:Circle()).contentShape(Circle())
            }.buttonStyle(.plain).padding(12)
            .accessibilityLabel("放大图片 \(picture.id+1)").help("查看大图")
        }
    }
}

struct MediaDetail:View {
    @EnvironmentObject var desk:Desk
    @Environment(\.dismiss) private var dismiss
    @LocalState private var selected:MediaCollection.Picture
    @LocalState private var renderer=GalleryRenderer()
    init(picture:MediaCollection.Picture) { _selected=LocalState(initialValue:picture) }
    var body:some View {
        let list=desk.media?.visible ?? []
        let i=list.firstIndex { $0.id==selected.id } ?? 0
        let checked=desk.media?.chosen.contains(selected.id) == true
        VStack(spacing:0) {
            HStack(spacing:12) {
                Text(selected.detail).font(.headline).lineLimit(1).truncationMode(.middle)
                Spacer()
                Text(selected.pixels+"   "+selected.format).foregroundStyle(Color.dim)
                Button("完成") { dismiss() }.keyboardShortcut(.cancelAction)
            }.padding(15)
            Divider()
            GalleryImage(picture:selected,renderer:renderer,large:true)
                .padding(18).background(Color.deskBG)
            Divider()
            HStack(spacing:15) {
                Button { if i>0 { selected=list[i-1] } } label: { Label("上一张",systemImage:"chevron.left") }
                    .keyboardShortcut(.leftArrow,modifiers:[]).disabled(i==0)
                Text("\(i+1) / \(list.count)").monospacedDigit().foregroundStyle(Color.dim)
                Button { if i+1<list.count { selected=list[i+1] } } label: { Label("下一张",systemImage:"chevron.right") }
                    .keyboardShortcut(.rightArrow,modifiers:[]).disabled(i+1>=list.count)
                Spacer()
                Button { desk.toggleMedia(selected.id) } label: {
                    Label(checked ? "已选中":"选入导出",systemImage:checked ? "checkmark.circle.fill":"circle")
                }.keyboardShortcut(.space,modifiers:[]).help("按空格勾选或取消")
            }.padding(15)
        }.frame(width:756,height:508).background(Color.paperBG).foregroundStyle(Color.ink)
    }
}

struct MediaGallery:View {
    @EnvironmentObject var desk:Desk
    @LocalState private var renderer=GalleryRenderer()
    private var pdfs:Bool {
        desk.pages.allSatisfy { desk.original($0).pathExtension.lowercased()=="pdf" }
    }

    var body:some View {
        let visible=desk.media?.visible ?? []
        let chosen=desk.media?.chosen ?? []
        let count=visible.lazy.filter { chosen.contains($0.id) }.count
        HStack(spacing:0) {
            VStack(spacing:0) {
                HStack(spacing:15) {
                    Text("\(visible.count) 张图片").font(.headline).monospacedDigit()
                    Spacer()
                    Group {
                        Button("全选") { desk.setMediaChoice(.all) }.help("全选当前显示的图片 ⌘A")
                        Button("反选") { desk.setMediaChoice(.invert) }
                        Button("清空") { desk.setMediaChoice(.none) }
                    }.buttonStyle(.link).disabled(visible.isEmpty)
                }.padding(.horizontal,19).frame(height:48)
                Divider()
                if visible.isEmpty {
                    empty.frame(maxWidth:.infinity,maxHeight:.infinity).background(Color.deskBG)
                } else {
                    ScrollView {
                        LazyVGrid(columns:[GridItem(.adaptive(minimum:172,maximum:258),spacing:13)],spacing:13) {
                            ForEach(visible) { item in
                                GalleryTile(picture:item,renderer:renderer,chosen:chosen.contains(item.id),
                                            toggle:{ desk.toggleMedia(item.id) },enlarge:{ desk.mediaFocus=item })
                            }
                        }.padding(16)
                    }.background(Color.deskBG)
                }
            }
            Divider()
            VStack(spacing:0) {
                ScrollView {
                    VStack(alignment:.leading,spacing:18) {
                        if let picked=desk.media { filters(picked) }
                        if (pdfs && desk.pages.count>1) || !desk.options.range.isEmpty {
                            VStack(alignment:.leading,spacing:8) {
                                HStack {
                                    Text("提取页码").font(.headline)
                                    Spacer()
                                    if !desk.options.range.isEmpty {
                                        Button("全部") { desk.options.range="" }.buttonStyle(.link)
                                    }
                                }
                                TextField("全部，或 \(PageSelection.example(desk.pages.count))",text:$desk.options.range)
                                    .textFieldStyle(.roundedBorder)
                                    .controlSize(.large).accessibilityLabel("提取页码")
                            }
                        }
                        if let picked=desk.media { output(picked,visible:visible) }
                        Button { desk.changeTool(.raster) } label: {
                            Label("改为导出整页",systemImage:"doc.richtext")
                        }.buttonStyle(.link)
                    }.frame(maxWidth:.infinity,alignment:.leading).padding(17)
                }
                Divider()
                VStack(spacing:12) {
                    HStack {
                        DestinationPicker()
                        Spacer()
                        Text("已选 \(count)").lineLimit(1).font(.callout).monospacedDigit().foregroundStyle(Color.dim)
                    }
                    HStack(spacing:6) {
                        Button { desk.quickSave() } label: {
                            Text("导出 \(count) 张").lineLimit(1).frame(maxWidth:.infinity)
                        }.buttonStyle(FilledButton()).help("导出所选图片 ⌘S")
                        IconButton("square.and.arrow.up","另存为 ⇧⌘S") { desk.chooseOutput() }
                    }.disabled(count==0)
                }.padding(16)
            }.frame(width:235)
        }
        .task(id:desk.mediaRequest) {
            if !desk.options.range.isEmpty {
                do { try await Task.sleep(for:.milliseconds(230)) } catch { return }
            }
            await desk.prepareMedia()
        }
        .sheet(item:$desk.mediaFocus) { picture in MediaDetail(picture:picture).environmentObject(desk) }
    }

    @ViewBuilder private var empty:some View {
        if let message=desk.mediaIssue {
            VStack(spacing:13) {
                Image(systemName:"photo.on.rectangle.angled").font(.system(size:30)).foregroundStyle(Color.dim)
                Text(message).multilineTextAlignment(.center).frame(maxWidth:320)
                if !desk.options.range.isEmpty {
                    Button("恢复全部页") { desk.options.range="" }
                } else { Button("重试") { desk.clearMedia() } }
            }.padding()
        } else if desk.media != nil {
            VStack(spacing:14) {
                Text("没有符合条件的图片").foregroundStyle(Color.dim)
                Button("重置筛选") { desk.media?.minEdge=0; desk.media?.source=nil }
            }
        } else { ProgressView("正在提取图片…") }
    }

    private func binding<Value>(_ key:WritableKeyPath<MediaSelection,Value>,_ fallback:Value) -> Binding<Value> {
        Binding(get:{ desk.media?[keyPath:key] ?? fallback },set:{ desk.media?[keyPath:key]=$0 })
    }

    @ViewBuilder private func filters(_ picked:MediaSelection) -> some View {
        if picked.collection.sources.count>1 {
            VStack(alignment:.leading,spacing:7) {
                Text("来源").font(.headline)
                Menu {
                    Picker("来源",selection:binding(\.source,nil)) {
                        Text("全部文件（\(picked.collection.sources.count)）").tag(URL?.none)
                        ForEach(picked.collection.sources,id:\.self) { file in
                            Text(file.lastPathComponent).tag(Optional(file))
                        }
                    }
                } label: {
                    Text(picked.source?.lastPathComponent ?? "全部文件（\(picked.collection.sources.count)）")
                        .lineLimit(1).truncationMode(.middle).frame(maxWidth:.infinity,alignment:.leading)
                }.frame(maxWidth:.infinity,alignment:.leading).help(picked.source?.path ?? "按来源筛选")
            }
        }
        VStack(alignment:.leading,spacing:8) {
            Text("尺寸").font(.headline)
            Picker("尺寸",selection:binding(\.minEdge,0)) {
                Text("全部尺寸").tag(0)
                ForEach([300,800,1600,2400],id:\.self) { n in Text("长边 ≥ \(n) 像素").tag(n) }
            }.labelsHidden()
            if picked.collection.duplicates>0,picked.source==nil {
                Toggle("相同图片只留一张",isOn:binding(\.oneCopy,false))
                    .help("只合并文件内容完全相同的图片，优先保留已勾选的那张")
            }
        }
    }
    @ViewBuilder private func output(_ picked:MediaSelection,visible:[MediaCollection.Picture]) -> some View {
        VStack(alignment:.leading,spacing:9) {
            if pdfs {
                Text("导出为 PNG").font(.headline)
            } else {
                Text("导出格式").font(.headline)
                Picker("导出格式",selection:binding(\.png,false)) {
                    Text("原格式").tag(false)
                    Text("转 PNG").tag(true)
                }.pickerStyle(.segmented).labelsHidden()
            }
            Group {
                if !picked.png && !pdfs {
                    Text("原图可能含裁切区外内容和拍摄信息。")
                    if desk.pages.contains(where:{ desk.original($0).pathExtension.lowercased()=="pdf" }) {
                        Text("PDF 图片保存为 PNG。")
                    }
                } else { Text("图片可能包含页面裁切区外的内容。") }
                if picked.png && visible.contains(where:{ $0.frames>1 && picked.chosen.contains($0.id) }) {
                    Text("动图或多帧图片只导出第一帧。").foregroundStyle(Color.orange)
                }
                if picked.collection.skipped>0 {
                    Text("已略过 \(picked.collection.skipped) 张无法读取的图片。")
                }
            }.font(.caption).foregroundStyle(Color.dim).fixedSize(horizontal:false,vertical:true)
        }
    }
}
