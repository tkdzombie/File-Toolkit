import SwiftUI

struct RowSources:View {
    @EnvironmentObject private var desk:Desk
    let work:RowWorkspace
    let current:Int?
    let show:(Int)->Void

    private var selected:[RowPick] { work.plan.enabled }
    private var isPair:Bool { work.plan.pair && selected.count==2 }

    var body:some View {
        VStack(spacing:0) {
            HStack(spacing:8) {
                Text("来源").font(.headline)
                Text("\(selected.count)/\(work.plan.picks.count)").font(.callout).monospacedDigit().foregroundStyle(Color.dim)
                Spacer(minLength:0)
                Menu {
                    Button("全选") { desk.setPicks(.all) }
                    Button("全不选") { desk.setPicks(.none) }
                    Button("反选") { desk.setPicks(.invert) }
                    Divider()
                    Button("倒序") { desk.changeRows(saveUndo:true) { $0.picks.reverse() } }
                } label:{ Image(systemName:"ellipsis.circle") }.menuStyle(.borderlessButton)
                    .menuIndicator(.hidden).fixedSize().accessibilityLabel("选择来源")
                IconButton("plus","添加表格") { desk.chooseFiles() }
            }.padding(.leading,14).padding(.trailing,8).frame(height:50)
            Divider()
            ScrollView {
                LazyVStack(spacing:5) {
                    ForEach(Array(work.plan.picks.enumerated()),id:\.element.id) { index,pick in
                        item(index,pick,work.book.grids[pick.id])
                            .orderItem(work.orderIDs[pick.id])
                    }
                    Button { desk.chooseFiles() } label: {
                        Label("添加表格",systemImage:"plus.circle")
                            .foregroundStyle(Color.linkInk).frame(maxWidth:.infinity).frame(height:40)
                            .overlay {
                                RoundedRectangle(cornerRadius:8).strokeBorder(Color.linkInk.opacity(0.32),
                                    style:StrokeStyle(lineWidth:1,dash:[4,4]))
                            }.contentShape(Rectangle())
                    }.buttonStyle(.plain).padding(.top,5)
                }.padding(9)
            }
            .ordering(.rail,enabled:work.plan.picks.count>1 && desk.busy==nil) { a,b in
                guard let first=work.orderIDs.firstIndex(of:a),let second=work.orderIDs.firstIndex(of:b),
                      let from=work.plan.picks.firstIndex(where: { $0.id==first }),
                      let to=work.plan.picks.firstIndex(where: { $0.id==second }) else { return }
                desk.moveRows(from:from,to:to)
            }.background(Color.deskBG)
            if work.book.hiddenSheets>0 {
                Text("略过 \(work.book.hiddenSheets) 张隐藏表")
                    .font(.caption).foregroundStyle(Color.dim).padding(9)
            }
        }
    }

    private func role(_ pick:RowPick) -> String? {
        guard isPair,pick.included else { return nil }
        let primary=selected.first?.id==pick.id
        return work.plan.options.mode == .compare ? (primary ? "原表":"新表"):(primary ? "主表":"对照")
    }

    private func item(_ index:Int,_ pick:RowPick,_ grid:RowGrid) -> some View {
        let on=current==pick.id
        let detail=role(pick)
        let isBook=grid.file.pathExtension.lowercased()=="xlsx"
        return HStack(spacing:7) {
            Toggle(isOn:Binding(get:{ pick.included },set:{ value in
                desk.changeRows(saveUndo:true) { plan in
                    if let i=plan.picks.firstIndex(where:{ $0.id==pick.id }) { plan.picks[i].included=value }
                }
            })) { Text("选择 "+grid.source) }.toggleStyle(.checkbox).labelsHidden().accessibilityLabel("选择 "+grid.source)
                .disabled(grid.lines.isEmpty)
            Button { show(pick.id) } label: {
                VStack(alignment:.leading,spacing:5) {
                    HStack(spacing:4) {
                        if let detail {
                            Text(detail).font(.system(size:10,weight:.medium)).foregroundStyle(Color.linkInk)
                                .padding(.horizontal,4).padding(.vertical,1).background(Color.linkInk.opacity(0.1),in:Capsule())
                        }
                        Text(grid.file.lastPathComponent).font(.system(size:12,weight:.medium)).truncationMode(.middle)
                    }.lineLimit(1)
                    HStack(spacing:5) {
                        if isBook {
                            Image(systemName:"tablecells").font(.caption).foregroundStyle(Tool.sheetRows.color)
                            Text(grid.name).truncationMode(.middle)
                        }
                        Text(pick.range.isEmpty ? "空表":pick.range).monospacedDigit().lineLimit(1)
                    }.font(.system(size:11)).foregroundStyle(Color.dim).lineLimit(1)
                }.frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
            }.buttonStyle(.plain).help(grid.source+" · 查看源表或拖动排序")
                .accessibilityLabel("查看 "+grid.source)
            Image(systemName:"line.3.horizontal").font(.system(size:10)).foregroundStyle(Color.dim.opacity(0.8))
                .accessibilityHidden(true)
        }.padding(.horizontal,9).frame(height:56)
            .background(on ? Color.linkInk.opacity(0.08):Color.paperBG,in:RoundedRectangle(cornerRadius:9))
            .overlay(RoundedRectangle(cornerRadius:9).strokeBorder(on ? Color.linkInk:Color.line,lineWidth:on ? 1.4:0.6))
            .contextMenu {
                Button("仅选此表") { choose { $0.id==pick.id } }.disabled(grid.lines.isEmpty)
                if isBook {
                    Button("勾选全部同名表") { choose { $0.name==grid.name } }
                    Button("仅选这份工作簿") { choose { $0.file==grid.file } }
                }
                Divider()
                Button("上移") { desk.moveRows(from:index,to:index-1) }.disabled(index==0)
                Button("下移") { desk.moveRows(from:index,to:index+1) }.disabled(index+1==work.plan.picks.count)
            }
    }
    private func choose(_ include:(RowGrid)->Bool) {
        desk.changeRows(saveUndo:true) { plan in
            for i in plan.picks.indices { plan.picks[i].included=include(work.book.grids[plan.picks[i].id]) }
        }
    }
}
