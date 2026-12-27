import SwiftUI

struct RowViewport:View {
    @EnvironmentObject private var desk:Desk
    let model:RowDisplay
    @Binding var search:Bool
    let select:(CellSpan,Bool)->Void
    @LocalState private var offset=0
    @LocalState private var query=""
    @LocalState private var hits=[RowDisplay.Cell]()
    @LocalState private var current=0
    @LocalState private var scanning=false
    @FocusState private var typing:Bool
    private var focus:RowDisplay.Cell? {
        search && hits.indices.contains(current) ? hits[current]:nil
    }
    private var start:Int {
        max(0,min(max(0,model.columnCount-1)/RowBrowser.pageSize*RowBrowser.pageSize,offset))
    }

    var body:some View {
        VStack(spacing:0) {
            if search {
                HStack(spacing:5) {
                    TextField("查找当前表",text:$query).textFieldStyle(.roundedBorder)
                        .focused($typing).onSubmit { move(1) }.onExitCommand { search=false }
                    if scanning { ProgressView().controlSize(.small) }
                    else if !query.isEmpty {
                        Text(hits.isEmpty ? "未找到":"\(current+1)/\(hits.count)"+(hits.count==10000 ? "+":""))
                            .font(.caption).monospacedDigit().foregroundStyle(Color.dim).fixedSize()
                    }
                    IconButton("chevron.up","上一个") { move(-1) }.disabled(hits.isEmpty)
                    IconButton("chevron.down","下一个") { move(1) }.disabled(hits.isEmpty)
                    IconButton("xmark","关闭查找") { search=false }
                }.padding(.horizontal,12).frame(height:42)
                    .onAppear { typing=true }
                Divider()
            }
            if model.columnCount>RowBrowser.pageSize {
                HStack {
                    IconButton("chevron.left","上一组列") { offset=max(0,start-RowBrowser.pageSize) }.disabled(start==0)
                    Text("第 \(start+1)–\(min(start+RowBrowser.pageSize,model.columnCount)) 列，共 \(model.columnCount) 列")
                        .font(.callout).monospacedDigit()
                    IconButton("chevron.right","下一组列") { offset=start+RowBrowser.pageSize }
                        .disabled(start+RowBrowser.pageSize>=model.columnCount)
                }
            }
            if model.rowCount==0 {
                Text(model.isSource ? "没有可见数据":"没有差异").foregroundStyle(Color.dim)
                    .frame(maxWidth:.infinity,maxHeight:.infinity)
            } else {
                RowBrowser(model:model,focus:focus,offset:start,select:select)
                    .frame(maxWidth:.infinity,maxHeight:.infinity)
            }
        }
        .onChange(of:desk.focusRowSearch) { _,_ in if search { typing=true } }
        .onChange(of:model.key) { _,_ in offset=0 }
        .task(id:model.key+(search ? "/open/":"/closed/")+query) {
            hits=[]
            current=0
            scanning=search && !query.isEmpty
            guard scanning else { return }
            do {
                try await Task.sleep(for:.milliseconds(140))
                let sheet=model,text=query
                let worker=Task.detached(priority:.userInitiated) { try sheet.search(text) }
                let result=try await withTaskCancellationHandler { try await worker.value } onCancel:{ worker.cancel() }
                try Task.checkCancellation()
                hits=result
                if let first=hits.first { offset=first.column/RowBrowser.pageSize*RowBrowser.pageSize }
                scanning=false
            } catch { if !Task.isCancelled { scanning=false } }
        }
    }
    private func move(_ step:Int) {
        guard !hits.isEmpty else { return }
        current=(hits.count+current+step)%hits.count
        offset=hits[current].column/RowBrowser.pageSize*RowBrowser.pageSize
    }
}

struct RowRange:View {
    @EnvironmentObject private var desk:Desk
    let pick:RowPick
    let initial:RowPick
    private func setting<T>(_ path:WritableKeyPath<RowPick,T>) -> Binding<T> {
        Binding(get:{ self.pick[keyPath:path] },set:{ value in
            desk.changeRows { plan in
                if let i=plan.picks.firstIndex(where: { $0.id==pick.id }) { plan.picks[i][keyPath:path]=value }
            }
        })
    }
    var body:some View {
        HStack(spacing:12) {
            Text("区域").foregroundStyle(Color.dim)
            TextField("A1:D100",text:setting(\.range))
                .font(.system(size:12,design:.monospaced))
                .textFieldStyle(.roundedBorder).accessibilityLabel("单元格区域")
                .frame(minWidth:82,maxWidth:162).id(pick.id)
            Toggle("首行作表头",isOn:setting(\.firstIsHeader)).toggleStyle(.checkbox).fixedSize()
            Spacer(minLength:0)
            Button("恢复") {
                desk.changeRows(saveUndo:true) { plan in
                    if let i=plan.picks.firstIndex(where: { $0.id==pick.id }) {
                        plan.picks[i].range=initial.range
                        plan.picks[i].firstIsHeader=true
                    }
                }
            }.buttonStyle(.link).disabled(pick.range==initial.range && pick.firstIsHeader)
        }.font(.callout).padding(.horizontal,14).frame(height:42)
    }
}
