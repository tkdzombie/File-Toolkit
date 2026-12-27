import Foundation

extension Desk {
    var splittingOffice:Bool { tool == .officeAssembly && options.assembly.splits(sourceCount) }

    func clearAssembly() {
        if let current=assemblyInfo,!current.parts.isEmpty { previousAssembly=current }
        if assemblyInfo != nil { assemblyInfo=nil }
        if assemblyIssue != nil { assemblyIssue=nil }
        assemblyRequest=UUID()
    }

    func prepareAssembly() async {
        guard tool == .officeAssembly,assemblyInfo==nil,!Task.isCancelled else { return }
        let token=assemblyRequest
        let batch=ExportJob(pages:pages,tool:.officeAssembly,options:options,originals:originals)
        do {
            // A user typing a range must never block the main thread or
            // see the result of an earlier set of inputs.
            if batch.options.assembly.custom { try await Task.sleep(for:.milliseconds(150)) }
            let worker=Task.detached(priority:.userInitiated) { try AssemblyInfo(batch) }
            var info=try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
            guard token==assemblyRequest,tool == .officeAssembly,!Task.isCancelled else { return }
            assemblyIssue=nil
            if let prior=previousAssembly,!info.parts.isEmpty { info.restore(from:prior); previousAssembly=nil }
            assemblyInfo=info
        } catch is CancellationError { return }
        catch {
            guard token==assemblyRequest,tool == .officeAssembly,!Task.isCancelled else { return }
            assemblyIssue=error.localizedDescription
        }
    }

    func chooseAssembly(_ choice:AssemblyInfo.Choice) {
        guard busy==nil else { return }
        assemblyInfo?.choose(choice)
    }

    func omitBlockedParts() {
        guard busy==nil,var info=assemblyInfo else { return }
        info.selected.subtract(info.unavailable(freeze:options.assembly.freeze))
        assemblyInfo=info
    }

    func toggleAssembly(_ id:Int) {
        guard busy==nil,var info=assemblyInfo,info.parts.indices.contains(id) else { return }
        if !info.selected.insert(id).inserted { info.selected.remove(id) }
        assemblyInfo=info
    }

    var assemblyRows:[Sheet] {
        var seen=Set<URL>()
        return pages.filter { seen.insert($0.fileGroup).inserted }
    }

    func reverseOffice() {
        guard tool == .officeAssembly,busy==nil,options.range.isEmpty else { return }
        let groups=Dictionary(grouping:pages,by:\.fileGroup)
        let rows=assemblyRows
        guard rows.count>=2,rows.flatMap({ groups[$0.fileGroup] ?? [] }).map(\.id)==pages.map(\.id) else { return }
        checkpoint()
        pages=rows.reversed().flatMap { groups[$0.fileGroup] ?? [] }
        clearRange()
    }

    func reorderOffice(from:Int,to:Int) {
        let rows=assemblyRows
        guard tool == .officeAssembly,busy==nil,from != to,rows.indices.contains(from),rows.indices.contains(to),
              options.range.isEmpty else { return }
        let grouped=Dictionary(grouping:pages,by:\.fileGroup)
        var ids=rows.map(\.fileGroup)
        guard ids.flatMap({ grouped[$0] ?? [] }).map(\.id)==pages.map(\.id) else { return }
        checkpoint()
        ids.insert(ids.remove(at:from),at:to)
        pages=ids.flatMap { grouped[$0] ?? [] }
        selected=rows[from].id
        clearRange()
    }
}
