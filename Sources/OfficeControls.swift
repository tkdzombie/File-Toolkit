import SwiftUI

struct OfficeControls: View {
    @EnvironmentObject var desk: Desk
    private var issue: String? {
        do { _ = try desk.job(); return nil }
        catch { return error.localizedDescription }
    }
    var body: some View {
        VStack(alignment:.leading,spacing:10) {
            Text("目标格式").fontWeight(.semibold)
            Picker("目标格式",selection:$desk.options.officeFamily) {
                ForEach(OfficeFamily.allCases,id:\.self) { Text($0.rawValue).tag($0) }
            }.labelsHidden().controlSize(.large)
            Text(desk.options.officeFamily.detail).foregroundStyle(Color.dim).font(.callout)
            if let issue {
                Text(issue).foregroundStyle(.orange).font(.caption)
                if !desk.options.range.isEmpty { Button("使用全部页面") { desk.options.range = "" } }
            } else {
                Text("每个原件单独转换，同格式直接复制。导出后请核对公式和字体。")
                    .font(.caption).foregroundStyle(Color.dim)
                Divider()
                if let job = try? desk.job() {
                    ForEach(job.bySource.compactMap(\.first)) { item in
                        HStack(spacing:5) {
                            Text(job.original(item).lastPathComponent).lineLimit(1).truncationMode(.middle)
                            Spacer(minLength:2)
                            Image(systemName:"arrow.right").font(.caption)
                            Text(job.officeOutput(item)?.rawValue.uppercased() ?? "").fontWeight(.medium)
                        }.font(.callout).help(job.original(item).lastPathComponent)
                    }
                }
            }
        }.fixedSize(horizontal:false,vertical:true)
    }
}

extension Inspector {
    var officeMatches: (count:Int,total:Int) {
        guard [.docx,.xlsx,.pptx,.rtf].contains(tool), desk.hasWord, let job = try? desk.job() else { return (0,0) }
        let batches = job.groups
        return (batches.filter { job.nativeOffice($0) != nil }.count,batches.count)
    }
}
