import SwiftUI

private struct OfficeBadge:View {
    let format:String
    private var tint:Color { format=="docx" ? .paper(0x286BD9,0x3676DE) :
        format=="xlsx" ? .paper(0x13855D,0x16986C) : .paper(0xD05330,0xDC6138) }
    var body:some View {
        ZStack(alignment:.topLeading) {
            RoundedRectangle(cornerRadius:6).fill(tint.opacity(0.14))
            VStack(alignment:.leading,spacing:4) {
                HStack(spacing:0) {
                    Spacer()
                    Capsule().fill(tint.opacity(0.52)).frame(width:9,height:3)
                }
                Text(format=="xlsx" ? "X":format=="pptx" ? "P":"W")
                    .font(.system(size:14,weight:.heavy,design:.rounded)).foregroundStyle(.white)
                    .frame(width:24,height:22).background(tint.gradient,in:RoundedRectangle(cornerRadius:5))
                    .offset(x:-7)
            }.padding(5)
        }.frame(width:31,height:38).padding(.horizontal,3).accessibilityHidden(true)
    }
}

struct AssemblySources:View {
    @EnvironmentObject private var desk:Desk

    var body:some View {
        let rows=desk.assemblyRows
        VStack(spacing:0) {
            HStack(spacing:13) {
                Text("文件顺序").font(.headline)
                Text("\(rows.count) 份").foregroundStyle(Color.dim)
                Spacer()
                if rows.count>1 {
                    Button("倒序") { desk.reverseOffice() }.buttonStyle(.link).disabled(!desk.options.range.isEmpty)
                }
                Button { desk.chooseFiles() } label: { Label("添加文件",systemImage:"plus") }
                    .controlSize(.regular)
            }.padding(.horizontal,19).frame(height:50)
            Divider()
            ScrollView {
                LazyVStack(spacing:9) {
                    ForEach(Array(rows.enumerated()),id:\.element.id) { index,page in
                        source(page,index:index,total:rows.count)
                    }
                    Button { desk.chooseFiles() } label: {
                        Label("拖入或添加文件",systemImage:"plus.circle")
                            .font(.system(size:13,weight:.medium))
                            .foregroundStyle(Color.linkInk).frame(maxWidth:.infinity).frame(height:53)
                            .overlay {
                                RoundedRectangle(cornerRadius:11).strokeBorder(Color.linkInk.opacity(0.35),
                                    style:StrokeStyle(lineWidth:1.1,dash:[5,5]))
                            }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }.padding(16)
            }.ordering(.office,enabled:desk.busy==nil && rows.count>1 && desk.options.range.isEmpty) { source,target in
                guard let from=rows.firstIndex(where:{ $0.id==source }),
                      let to=rows.firstIndex(where:{ $0.id==target }) else { return }
                desk.reorderOffice(from:from,to:to)
            }.background(Color.deskBG)
        }
    }
    private func source(_ page:Sheet,index:Int,total:Int) -> some View {
        let file=desk.original(page),details=desk.assemblyInfo?.details[file]
        let size=ByteCountFormatter.string(fromByteCount:Int64(page.convertedFrom?.1.size ?? page.revision?.size ?? 0),countStyle:.file)
        return HStack(spacing:11) {
            Image(systemName:"line.3.horizontal").foregroundStyle(Color.dim.opacity(0.65))
            Text("\(index+1)").font(.system(size:13,weight:.medium)).foregroundStyle(Color.dim)
                .monospacedDigit().frame(minWidth:16)
            OfficeBadge(format:file.pathExtension.lowercased())
            VStack(alignment:.leading,spacing:4) {
                Text(file.lastPathComponent).font(.system(size:14,weight:.medium)).lineLimit(1).truncationMode(.middle)
                Text([details,size,file.deletingLastPathComponent().lastPathComponent]
                    .compactMap { $0 }.joined(separator:"   ·   "))
                    .font(.caption).foregroundStyle(Color.dim).lineLimit(1).truncationMode(.tail)
            }.help(file.path)
            Spacer(minLength:2)
            HStack(spacing:2) {
                IconButton("chevron.up","上移第 \(index+1) 份") { desk.reorderOffice(from:index,to:index-1) }
                    .disabled(index==0 || !desk.options.range.isEmpty)
                IconButton("chevron.down","下移第 \(index+1) 份") { desk.reorderOffice(from:index,to:index+1) }
                    .disabled(index==total-1 || !desk.options.range.isEmpty)
                IconButton("xmark","移除第 \(index+1) 份") { desk.delete(page.id,wholeFile:true) }
            }
        }.padding(.vertical,14).padding(.horizontal,14)
        .background(Color.paperBG,in:RoundedRectangle(cornerRadius:11))
        .overlay { RoundedRectangle(cornerRadius:11).strokeBorder(Color.line,lineWidth:1).allowsHitTesting(false) }
        .contentShape(Rectangle())
        .orderItem(page.id)
        .contextMenu {
            Button("移到最前") { desk.reorderOffice(from:index,to:0) }.disabled(index==0 || !desk.options.range.isEmpty)
            Button("移到最后") { desk.reorderOffice(from:index,to:total-1) }.disabled(index==total-1 || !desk.options.range.isEmpty)
            Divider()
            Button("在访达中显示") { NSWorkspace.shared.activateFileViewerSelecting([file]) }
            Button("移除文件") { desk.delete(page.id,wholeFile:true) }
        }
    }
}

struct AssemblyParts:View {
    @EnvironmentObject private var desk:Desk

    var body:some View {
        let info=desk.assemblyInfo
        let title=desk.assemblyRows.first.map { desk.original($0).lastPathComponent } ?? ""
        VStack(spacing:0) {
            HStack(spacing:14) {
                Text(desk.sourceCount>1 ? "拆分 \(desk.sourceCount) 份文件" : title)
                    .lineLimit(1).truncationMode(.middle).font(.headline)
                Spacer(minLength:7)
                Group {
                    Button("全选") { desk.chooseAssembly(.all) }.help("全选 ⌘A")
                    Button("反选") { desk.chooseAssembly(.invert) }
                    Button("清空") { desk.chooseAssembly(.none) }
                }.buttonStyle(.link).disabled(info==nil)
            }.padding(.horizontal,19).frame(height:50)
            Divider()
            Group {
                if let info {
                    ScrollView {
                        LazyVStack(spacing:8) {
                            ForEach(info.parts) { item in
                                part(item,selected:info.selected.contains(item.id))
                            }
                        }.padding(16)
                    }
                } else if let problem=desk.assemblyIssue {
                    VStack(spacing:14) {
                        Image(systemName:"doc.text.magnifyingglass").font(.system(size:30)).foregroundStyle(Color.dim)
                        Text(problem).lineSpacing(4).multilineTextAlignment(.center).frame(maxWidth:345)
                        if !desk.options.range.isEmpty {
                            Button("清除选页") { desk.options.range="" }
                        } else if desk.sourceCount>1 {
                            Button("查看文件列表") { desk.options.assembly.action = .merge }
                        } else { Button("改为合并") { desk.options.assembly.action = .merge } }
                    }.padding()
                } else { ProgressView("正在读取文档…") }
            }.frame(maxWidth:.infinity,maxHeight:.infinity).background(Color.deskBG)
        }
    }

    private func part(_ item:AssemblyInfo.Part,selected:Bool) -> some View {
        let check=desk.assemblyInfo?.checks[item.id]
        let needsChoice=check?.blocked==true || check != nil && !desk.options.assembly.freeze
        return HStack(spacing:10) {
            Button { desk.toggleAssembly(item.id) } label: {
                HStack(spacing:14) {
                    Image(systemName:selected ? "checkmark.square.fill":"square")
                        .foregroundStyle(selected ? Color.linkInk : Color.dim).font(.system(size:17))
                    Text(String(format:"%03d",item.id+1)).monospacedDigit().font(.system(size:12,weight:.medium))
                        .foregroundStyle(Color.dim)
                    VStack(alignment:.leading,spacing:4) {
                        Text(item.title).lineLimit(1).truncationMode(.middle).font(.system(size:14,weight:.medium))
                        if (desk.assemblyInfo?.files.count ?? 0)>1 {
                            Text(item.source.lastPathComponent).lineLimit(1).truncationMode(.middle)
                                .font(.caption).foregroundStyle(Color.dim)
                        }
                        if let check {
                            let text=check.blocked ? check.message : "\(check.values) 处跨表公式 · "+check.message
                            Label(text,systemImage:check.blocked ? "exclamationmark.octagon":needsChoice ? "exclamationmark.triangle":"checkmark.circle")
                                .font(.caption).lineLimit(check.blocked ? 2:1)
                                .foregroundStyle(needsChoice && selected ? Color.paper(0x9F500B,0xF5B36A):Color.dim)
                                .help(text)
                        }
                    }
                    Spacer(minLength:0)
                }.padding(.vertical,13).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel(item.name)
                .accessibilityValue(selected ? "已选中":"未选中")
                .accessibilityAddTraits(selected ? [.isSelected]:[]).help(item.name+(check.map { "\n"+$0.message } ?? ""))
                .accessibilityHint(check?.message ?? "")
            IconButton("eye","预览第 \(item.id+1) 份") { Task { await desk.proofAssembly(item.id) } }
                .disabled(needsChoice)
        }.padding(.horizontal,14).frame(minHeight:54)
        .background(Color.paperBG,in:RoundedRectangle(cornerRadius:10))
        .overlay {
            RoundedRectangle(cornerRadius:10).strokeBorder(selected ? Color.linkInk.opacity(0.33):Color.line)
                .allowsHitTesting(false)
        }
    }
}
