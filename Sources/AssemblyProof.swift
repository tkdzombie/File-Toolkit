import Foundation

/// Preview the actual assembled output in a private workspace. A read of
/// an unselected part must not change the saved selection, output history
/// or original-file ordering.
final class AssemblyProof:Identifiable {
    let id=UUID()
    let title:String
    let pages:[Sheet]
    private let scratch:Scratch

    init(_ job:ExportJob,title:String) throws {
        let work=try Scratch()
        self.title=title
        scratch=work
        do {
            let file:URL
            if job.splitsOffice {
                let folder=try job.execute(to:work.root) { _,_ in }
                let files=try FileManager.default.contentsOfDirectory(at:folder,includingPropertiesForKeys:nil,
                                                                     options:.skipsHiddenFiles)
                guard files.count==1,let result=files.first else { throw DeskError("请每次预览一份文件。") }
                file=result
            } else {
                file=try job.execute(to:work.url("合并."+job.suffix)) { _,_ in }
            }
            let pdf=work.url("预览.pdf")
            try WordConverter.convert(file,to:pdf)
            pages=try PDFEngine.load(pdf)
            guard !pages.isEmpty else { throw DeskError("未生成可查看的页面。") }
            try Task.checkCancellation()
        } catch {
            work.clean()
            throw error
        }
    }
    deinit { scratch.clean() }
}

extension Desk {
    func proofAssembly(_ part:Int?=nil) async {
        guard tool == .officeAssembly,busy==nil,assemblyProof==nil else { return }
        busy="正在生成排版预览…"
        let generation=assemblyRequest
        defer { busy=nil }
        do {
            let title:String
            var job=ExportJob(pages:pages,tool:.officeAssembly,options:options,originals:originals)
            if let part,var info=assemblyInfo,info.parts.indices.contains(part),job.splitsOffice {
                title=info.parts[part].name
                info.selected=[part]
                job.assembly=info
            } else {
                guard !job.splitsOffice else { throw DeskError("请先从列表选择一份文件。") }
                title=job.name(pages,number:0)
            }
            let prepared=job
            let preview=try await background { try AssemblyProof(prepared,title:title) }
            guard generation==assemblyRequest,tool == .officeAssembly else { throw CancellationError() }
            assemblyProof=preview
        } catch is CancellationError { toast("已停止") }
        catch { self.error=error.localizedDescription }
    }
}
