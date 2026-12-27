import SwiftUI

struct OfficeSlimControls:View {
    @EnvironmentObject private var desk:Desk
    private var slim:OfficeSlimOptions { desk.options.slim }
    private var limited:Binding<Bool> {
        .init(get:{ slim.limitKB != nil },set:{ desk.options.slim.limitKB=$0 ? 5000 : nil })
    }
    private var limit:Binding<Int> {
        .init(get:{ slim.limitKB ?? 5000 },set:{ desk.options.slim.limitKB=$0 })
    }
    private var issue:String? {
        do { _=try desk.job(); return nil }
        catch { return error.localizedDescription }
    }
    private func size(_ bytes:Int64) -> String {
        ByteCountFormatter.string(fromByteCount:bytes,countStyle:.file)
    }
    var body:some View {
        VStack(alignment:.leading,spacing:12) {
            Text("图片画质").fontWeight(.semibold)
            Picker("图片画质",selection:$desk.options.slim.quality) {
                ForEach(OfficeSlimOptions.Quality.allCases,id:\.self) { Text($0.rawValue).tag($0) }
            }.labelsHidden().pickerStyle(.segmented).disabled(limited.wrappedValue)
            Toggle("限制每份大小",isOn:limited)
            if limited.wrappedValue {
                HStack {
                    TextField("体积上限",value:limit,format:.number.grouping(.never))
                        .multilineTextAlignment(.trailing).textFieldStyle(.roundedBorder)
                    Text("KB")
                }
                HStack {
                    ForEach([1,2,5,10],id:\.self) { mb in
                        Button("\(mb) MB") { limit.wrappedValue=mb*1000 }
                    }
                }.font(.caption).buttonStyle(.plain).foregroundStyle(Color.linkInk)
                Text("按上限自动调整画质").font(.caption).foregroundStyle(Color.dim)
            }
            if let issue {
                Text(issue).foregroundStyle(.orange).font(.callout)
                if !desk.options.range.isEmpty {
                    Button("恢复全部页码") { desk.clearRange() }.buttonStyle(.link)
                }
            } else if let result=desk.compressed {
                VStack(alignment:.leading,spacing:5) {
                    Text("\(size(result.before)) → \(size(result.bytes))").font(.callout).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.8)
                    let saved=Int((result.before-result.bytes)*100/max(1,result.before))
                    Text(saved>0 ? "节省 \(saved)%" : (result.before==result.bytes ? "保留原大小" : "节省不足 1%"))
                        .font(.title3.weight(.semibold)).foregroundStyle(Color.linkInk)
                }
                Picker("预览",selection:$desk.showOriginal) {
                    Text("原稿").tag(true)
                    Text("瘦身后").tag(false)
                }.labelsHidden().pickerStyle(.segmented)
            } else {
                Button { desk.previewSize() } label: {
                    Label("试算大小",systemImage:"eye").frame(maxWidth:.infinity)
                }.controlSize(.large)
            }
            if issue==nil {
                Divider()
                ForEach((try? desk.job().bySource.compactMap(\.first)) ?? []) { item in
                    let file=desk.original(item)
                    HStack(spacing:5) {
                        Text(verbatim:file.lastPathComponent).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength:0)
                        if let preview=desk.compressed?.officeFiles[item.id] {
                            Text(size(ExportJob.bytes(preview))).foregroundStyle(Color.linkInk)
                        } else { Text(size(ExportJob.bytes(file))).foregroundStyle(Color.dim) }
                    }.font(.callout).help(file.lastPathComponent)
                }
            }
            Button("改为压缩 PDF") { desk.changeTool(.compress) }.buttonStyle(.link)
        }.fixedSize(horizontal:false,vertical:true)
    }
}
