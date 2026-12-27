import SwiftUI

/// The same staging files feed both the zoomable preview and final export.
final class CompressionPreview {
    private let scratch: Scratch
    private let snapshot: InputSnapshot
    private let originals: InputSnapshot
    let pages:[UUID:Sheet]
    let officeFiles:[UUID:URL]
    private let mode:Tool
    private let settings:ExportOptions
    private let requests:[[UUID]]
    let before:Int64
    let bytes:Int64
    let count:Int

    init(_ job: ExportJob) throws {
        let scratch = try Scratch()
        var keep = false
        defer { if !keep { scratch.clean() } }
        let inputs = try InputSnapshot(job.pages)
        let parts = job.groups
        let whereTo = parts.count == 1 ? scratch.url("preview."+job.suffix) : scratch.root
        var names = [String]()
        let result = try job.execute(to:whereTo,ordered:{ names = $0 }) { _,_ in }
        let outputs = parts.count == 1 ? [result] : names.map { result.appendingPathComponent($0) }
        guard outputs.count == parts.count else { throw DeskError("预览文件数量异常。") }
        mode=job.tool
        settings=job.options
        requests=parts.map { $0.map(\.id) }
        var mapped = [UUID:Sheet](),office=[UUID:URL]()
        var proofs=outputs
        if job.tool == .officeSlim {
            var jobs=[WordConverter.Conversion]()
            for (index,output) in outputs.enumerated() {
                let pdf=scratch.url("proof\(index).pdf")
                jobs.append(.init(source:output,target:pdf))
                proofs[index]=pdf
                for page in parts[index] { office[page.id]=output }
            }
            for i in stride(from:0,to:jobs.count,by:12) {
                try WordConverter.convert(Array(jobs[i..<min(i+12,jobs.count)]))
            }
            before=parts.compactMap(\.first).reduce(Int64(0)) { $0+ExportJob.bytes(job.original($1)) }
        } else { before=job.inputBytes }
        for (path,batch) in zip(proofs,parts) {
            try Task.checkCancellation()
            guard let stamp = try FileStamp(path), stamp.regular else { throw DeskError("预览不可用。") }
            if job.tool == .officeSlim,try PDFEngine.openPDF(path).pageCount != batch.count {
                throw DeskError("瘦身后分页发生变化，请用较高画质重试。")
            }
            for (i,page) in batch.enumerated() {
                var reference = Sheet(source:path,index:i)
                reference.revision = stamp
                mapped[page.id] = reference
            }
        }
        self.scratch = scratch
        self.pages = mapped
        officeFiles=office
        count = outputs.count
        bytes = outputs.reduce(0) { $0 + ExportJob.bytes($1) }
        snapshot = try InputSnapshot(Array(mapped.values)+outputs.map { Sheet(source:$0) })
        originals = inputs
        try inputs.validate()
        keep = true
    }

    func validate() throws { try originals.validate(); try snapshot.validate() }
    func validate(_ job:ExportJob) throws {
        guard mode==job.tool,settings==job.options,requests==job.groups.map({ $0.map(\.id) }) else {
            throw DeskError("预览设置已变化，请重新试算。")
        }
        try validate()
    }
    deinit { scratch.clean() }
}

extension Desk {
    func previewSize() {
        guard (tool == .compress || tool == .officeSlim), busy == nil,!home else { return }
        window?.makeFirstResponder(nil)
        do {
            compressed = nil
            let task = try job()
            busy = "正在试算压缩大小…"
            Task {
                defer { busy = nil }
                do {
                    compressed = try await background { try CompressionPreview(task) }
                    showOriginal = false
                } catch is CancellationError { toast("已停止") }
                catch { self.error = error.localizedDescription }
            }
        } catch { self.error = error.localizedDescription }
    }
}

struct CompressionControls: View {
    @EnvironmentObject var desk:Desk
    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            if desk.hasWord && desk.pages.allSatisfy({ OfficeParts.extensions.contains(desk.original($0).pathExtension.lowercased()) }) {
                Button("保留 Office 格式") { desk.changeTool(.officeSlim) }.buttonStyle(.link)
            }
            Text("压缩方式").fontWeight(.semibold)
            Picker("压缩方式",selection:$desk.options.compression) {
                Text("无损").tag(-1)
                Text("轻度").tag(0)
                Text("标准").tag(1)
                Text("强力").tag(2)
                Text("指定大小").tag(3)
            }.labelsHidden().controlSize(.large)
            if desk.options.compression == 3 {
                HStack(spacing:6) {
                    Text("每份上限")
                    TextField("上限",value:$desk.options.pdfLimitKB,format:.number.grouping(.never))
                        .multilineTextAlignment(.trailing).textFieldStyle(.roundedBorder)
                    Text("KB")
                }
                HStack {
                    ForEach([500,1000,2000,5000],id:\.self) { kb in
                        Button(kb == 500 ? "500 KB" : "\(kb/1000) MB") { desk.options.pdfLimitKB = kb }
                    }
                }.font(.caption).buttonStyle(.plain).foregroundStyle(Color.linkInk)
                if !desk.options.compressionValid { Text("请输入 1 到 1000000 KB").font(.caption).foregroundStyle(.orange) }
            }
            if let result = desk.compressed {
                let label = result.count > 1 ? "共 " : ""
                Text(label + ByteCountFormatter.string(fromByteCount:result.bytes,countStyle:.file))
                    .font(.title3).bold().foregroundStyle(Color.linkInk)
                if let id = desk.current?.id, result.pages[id] != nil {
                    Picker("压缩预览",selection:$desk.showOriginal) {
                        Text("原图").tag(true)
                        Text("压缩后").tag(false)
                    }.pickerStyle(.segmented).labelsHidden()
                } else { Text("本页不在导出范围内").font(.caption).foregroundStyle(Color.dim) }
            } else {
                Button { desk.previewSize() } label: {
                    Label("试算大小",systemImage:"eye").frame(maxWidth:.infinity)
                }.controlSize(.large).disabled(!desk.options.compressionValid)
            }
        }
    }
}
