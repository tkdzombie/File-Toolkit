import Foundation

extension Desk {
    func clearRows() {
        rowWork=nil
        rowsIssue=nil
        restoreRows=nil
        rowRequest=UUID()
    }

    func prepareRows() async {
        guard tool == .sheetRows,!Task.isCancelled,rowWork?.report==nil,rowWork?.issue==nil else { return }
        let request=rowRequest
        let work=rowWork,saved=restoreRows
        let batch=ExportJob(pages:pages,tool:.sheetRows,options:options,originals:originals)
        do {
            if work != nil { try await Task.sleep(for:.milliseconds(85)) }
            let worker=Task.detached(priority:.userInitiated) { () throws -> RowWorkspace in
                if var work {
                    try work.calculate()
                    return work
                }
                return try RowWorkspace(batch,restoring:saved)
            }
            var calculated=try await withTaskCancellationHandler { try await worker.value } onCancel:{ worker.cancel() }
            guard request==rowRequest,tool == .sheetRows,!Task.isCancelled else { return }
            if let plan=rowWork?.plan { calculated.plan.separate=plan.separate }
            restoreRows=nil
            rowsIssue=nil
            rowWork=calculated
        } catch is CancellationError { return }
        catch {
            guard request==rowRequest,tool == .sheetRows,!Task.isCancelled else { return }
            rowWork=nil
            rowsIssue=error.localizedDescription
        }
    }

    func changeRows(saveUndo:Bool=false,_ edit:(inout RowPlan)->Void) {
        guard tool == .sheetRows,busy==nil,var work=rowWork else { return }
        let prior=work.plan
        edit(&work.plan)
        guard work.plan != prior else { return }
        if saveUndo { checkpoint() }
        if work.plan.options.mode != prior.options.mode {
            work.plan.options.key=""
            work.plan.options.otherKey=""
            work.plan.options.extra=nil
        }
        if work.plan.enabled.map(\.id) != prior.enabled.map(\.id) {
            work.plan.options.extra=nil
            if work.plan.pair {
                work.plan.options.key=""
                work.plan.options.otherKey=""
            }
        }
        if work.plan.options.otherKey != prior.options.otherKey { work.plan.options.extra=nil }
        work.plan.values=false
        work.report=nil
        work.issue=nil
        result=nil
        rowWork=work
        rowRequest=UUID()
    }

    func separateRows(_ separate:Bool) {
        guard tool == .sheetRows,busy==nil,rowWork?.plan.separate != separate else { return }
        rowWork?.plan.separate=separate
        result=nil
    }
    func allowRowValues(_ useValues:Bool) {
        guard tool == .sheetRows,busy==nil,rowWork?.report != nil else { return }
        rowWork?.plan.values=useValues
        result=nil
    }
    func moveRows(from:Int,to:Int) {
        changeRows(saveUndo:true) { plan in
            guard from != to,plan.picks.indices.contains(from),plan.picks.indices.contains(to) else { return }
            plan.picks.insert(plan.picks.remove(at:from),at:to)
        }
    }
    func setPicks(_ group:AssemblyInfo.Choice) {
        changeRows(saveUndo:true) { plan in
            for i in plan.picks.indices {
                switch group {
                case .all:plan.picks[i].included=true
                case .none:plan.picks[i].included=false
                case .invert:plan.picks[i].included.toggle()
                }
            }
        }
    }
    func swapRowSides() {
        changeRows(saveUndo:true) { plan in
            let positions=plan.picks.indices.filter { plan.picks[$0].included }
            if positions.count==2 { plan.picks.swapAt(positions[0],positions[1]) }
        }
    }
}
