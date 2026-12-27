import SwiftUI
import UniformTypeIdentifiers

struct NoteControls: View {
    @EnvironmentObject var desk: Desk
    let page: Sheet
    var masking: Bool { desk.tool == .redact }
    var kind: NoteKind { desk.brush.kind }
    var active: PageNote? { page.notes.first { $0.id == desk.activeNote } }

    private var tools: [NoteKind] {
        masking ? [.cover, .move] : [.text, .ink, .move, .tick, .cross, .stamp, .highlight, .frame, .arrow]
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: masking ? 2 : 3), spacing: 4) {
                ForEach(tools, id: \.self) { item in
                    let on = item == kind
                    Button {
                        desk.brush.kind = item
                        if item == .highlight { desk.brush.color = .gold }
                        else if desk.brush.color == .gold { desk.brush.color = .black }
                        if item == .stamp && desk.brush.image == nil { desk.chooseStamp() }
                    } label: {
                        VStack(spacing: 5) {
                            Image(systemName: item.symbol).font(.system(size: 16, weight: .medium))
                            Text(item.rawValue).font(.system(size: 11, weight: .medium))
                        }.frame(maxWidth: .infinity).frame(height: 51)
                            .foregroundStyle(on ? Color.linkInk : Color.ink)
                            .background(on ? Color.linkInk.opacity(0.11) : Color.pale, in: RoundedRectangle(cornerRadius: 8))
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel(item.rawValue).accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            if masking {
                Text("拖动框选。导出为图片型 PDF，请逐页检查遮盖范围。")
                    .font(.callout).foregroundStyle(Color.dim).fixedSize(horizontal: false, vertical: true)
            } else {
                if kind == .text {
                    HStack {
                        TextField("输入文字，再点页面", text: $desk.brush.value).textFieldStyle(.roundedBorder).controlSize(.large)
                        IconButton("calendar", "填入今天的日期") {
                            let formatter = DateFormatter()
                            formatter.locale = Locale(identifier: "zh_CN")
                            formatter.dateFormat = "yyyy年M月d日"
                            desk.brush.value = formatter.string(from: Date())
                        }
                    }
                } else if kind == .stamp {
                    Button { desk.chooseStamp() } label: {
                        HStack {
                            if let data = desk.brush.image, let image = NSImage(data: data) {
                                Image(nsImage: image).resizable().scaledToFit().frame(width: 58, height: 32)
                            }
                            Text(desk.brush.image == nil ? "选择图片…" : "更换图片…")
                        }.frame(maxWidth: .infinity)
                    }.controlSize(.large)
                    Text("单击放置，或拖动指定大小。").font(.caption).foregroundStyle(Color.dim)
                } else if kind == .ink {
                    Text("按住鼠标手写。仅作视觉签注。").font(.caption).foregroundStyle(Color.dim)
                }
                if kind == .text || kind == .stamp {
                    Button { desk.codeMaker = true } label: {
                        Label("插入二维码或条形码",systemImage:"qrcode")
                    }.buttonStyle(.link).font(.callout)
                }
                if kind != .stamp && kind != .move {
                    HStack(spacing: 12) {
                        ForEach(NoteColor.allCases, id: \.self) { color in
                            Button { desk.brush.color = color } label: {
                                Circle().fill(Color(nsColor: color.value)).frame(width: 21, height: 21)
                                    .overlay(Circle().stroke(Color.dim.opacity(0.2), lineWidth: 1))
                                    .overlay(Circle().stroke(desk.brush.color == color ? Color.linkInk : .clear, lineWidth: 1.7).padding(-3))
                                    .padding(3)
                            }.buttonStyle(.plain).accessibilityLabel(color.rawValue).help(color.rawValue)
                        }
                    }
                    if kind == .text || kind == .tick || kind == .cross {
                        Stepper("大小  \(Int(desk.brush.size))", value: $desk.brush.size, in: 8...100)
                    } else if kind != .highlight {
                        HStack {
                            Text("粗细")
                            Slider(value: $desk.brush.thickness, in: 0.5...8, step: 0.5)
                            Text(String(format: "%.1f", desk.brush.thickness)).monospacedDigit()
                        }
                    }
                }
            }
            if let active {
                Divider()
                HStack {
                    Text("选中 · " + active.kind.rawValue).font(.callout).foregroundStyle(Color.dim)
                    Spacer()
                    IconButton("trash", "移除选中标记") { desk.removeNote(active.id) }
                }
                if desk.pages.count > 1 {
                    Button { desk.repeatNote(active) } label: { Text("应用到其余页").frame(maxWidth: .infinity) }
                }
            } else if !page.notes.isEmpty {
                Text("选择“移动”后点选标记。").font(.caption).foregroundStyle(Color.dim)
            }
        }
    }
}

extension Desk {
    func repeatNote(_ note: PageNote) {
        guard busy == nil, pages.count > 1, current?.notes.contains(note) == true else { return }
        checkpoint()
        var changed = pages
        for i in changed.indices where i != index {
            var copy = note
            copy.id = UUID()
            changed[i].notes.append(copy)
        }
        pages = changed
        toast("已按页面相对位置复制，请逐页检查")
    }

    func chooseStamp(watermark:((Data?) -> Void)? = nil) {
        guard let window else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = Tool.pictures.compactMap { UTType(filenameExtension: $0) }
        panel.prompt = "选取图片"
        panel.beginSheetModal(for: window.attachedSheet ?? window) { [weak self] response in
            guard let self, response == .OK, let url = panel.url else { return }
            let opts = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 1800] as CFDictionary
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, opts),
                  let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
                if let watermark { watermark(nil) }
                else { self.error = "无法读取图片。" }
                return
            }
            if let watermark { watermark(data); return }
            self.brush.image = data
            self.brush.aspect = CGFloat(image.width) / CGFloat(image.height)
            self.brush.kind = .stamp
        }
    }
}
