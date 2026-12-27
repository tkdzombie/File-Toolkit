import SwiftUI

struct RowEditor:View {
    @EnvironmentObject private var desk:Desk
    var body:some View {
        Group {
            if let work=desk.rowWork { RowPanel(work:work) }
            else if let issue=desk.rowsIssue {
                VStack(spacing:14) {
                    Image(systemName:"tablecells").font(.system(size:30)).foregroundStyle(Color.dim)
                    Text(issue).frame(maxWidth:360).multilineTextAlignment(.center)
                    if !desk.options.range.isEmpty { Button("清除选页") { desk.options.range="" } }
                    else { Button("返回首页") { desk.requestHome() } }
                }.frame(maxWidth:.infinity,maxHeight:.infinity).background(Color.deskBG)
            } else {
                ProgressView("读取表格…").frame(maxWidth:.infinity,maxHeight:.infinity)
            }
        }.task(id:desk.rowRequest) { await desk.prepareRows() }
    }
}

private struct RowPanel:View {
    @EnvironmentObject private var desk:Desk
    let work:RowWorkspace
    @LocalState private var side=true
    @LocalState private var source:Int?
    @LocalState private var raw=false
    @LocalState private var group=0
    @LocalState private var search=false

    private var pick:RowPick? {
        work.plan.picks.first(where:{ $0.id==source }) ?? work.plan.enabled.first ?? work.plan.picks.first
    }
    private var model:RowDisplay? {
        if raw,let pick,work.book.grids.indices.contains(pick.id) {
            return RowDisplay(id:work.identity,position:pick.id,contents:.source(work.book.grids[pick.id],work.columns[pick.id],pick))
        }
        guard let report=work.report,!report.sheets.isEmpty else { return nil }
        let index=report.sheets.indices.contains(group) ? group:0
        return RowDisplay(id:report.id,position:index,contents:.result(report.sheets[index]))
    }

    var body:some View {
        HStack(spacing:0) {
            if side {
                RowSources(work:work,current:raw ? pick?.id:nil) { id in source=id;raw=true }
                    .frame(width:185)
                Divider()
            }
            VStack(spacing:0) {
                bar
                Divider()
                if raw,let pick {
                    RowRange(pick:pick,initial:work.defaults[pick.id])
                    Divider()
                }
                if let model {
                    RowViewport(model:model,search:$search) { area,header in
                        guard let id=pick?.id else { return }
                        desk.changeRows(saveUndo:true) { plan in
                            guard let i=plan.picks.firstIndex(where:{ $0.id==id }) else { return }
                            plan.picks[i].range=area.ref
                            if header { plan.picks[i].firstIsHeader=true }
                        }
                    }
                } else if let issue=work.issue {
                    errorPanel(issue)
                } else {
                    ProgressView().controlSize(.small).frame(maxWidth:.infinity,maxHeight:.infinity)
                }
                Divider()
                status
            }.frame(minWidth:300,maxWidth:.infinity,maxHeight:.infinity).background(Color.paperBG)
            Divider()
            RowRules(work:work,showIssue:raw).frame(width:243)
        }
        .onChange(of:work.report?.id) { _,_ in
            if let count=work.report?.sheets.count,group>=count { group=0 }
        }
        .onChange(of:desk.focusRowSearch) { _,_ in search=true }
    }

    private var bar:some View {
        HStack(spacing:9) {
            IconButton("sidebar.leading",side ? "隐藏来源":"显示来源") { side.toggle() }
            Picker("查看",selection:$raw) {
                Text("结果").tag(false)
                Text("源表").tag(true)
            }.pickerStyle(.segmented).labelsHidden().frame(width:118)
            Spacer(minLength:1)
            if raw,let pick {
                Menu {
                    ForEach(work.plan.picks) { item in
                        Button(work.book.grids[item.id].source) { source=item.id }
                    }
                } label:{ Text(work.book.grids[pick.id].source).lineLimit(1).truncationMode(.middle) }
                    .menuStyle(.borderlessButton).frame(maxWidth:245).fixedSize(horizontal:false,vertical:true)
            } else if let report=work.report,!report.sheets.isEmpty {
                if report.sheets.count>1 {
                    Picker("查看分组",selection:$group) {
                        ForEach(report.sheets.indices,id:\.self) { i in
                            Text(report.sheets[i].name+" · \(report.sheets[i].rows.count) 行").tag(i)
                        }
                    }.labelsHidden().frame(maxWidth:210)
                } else {
                    Text("\(report.count) 行 · \(report.sheets[0].headers.count) 列").font(.callout)
                        .foregroundStyle(Color.dim).monospacedDigit().lineLimit(1)
                }
            }
            IconButton("magnifyingglass","表内查找 ⌘F") { search.toggle() }.disabled(model==nil)
        }.padding(.horizontal,12).frame(height:50)
    }

    private func errorPanel(_ issue:String) -> some View {
        VStack(spacing:15) {
            Image(systemName:"tablecells").font(.system(size:30)).foregroundStyle(Color.dim)
            Text(issue).frame(maxWidth:340).multilineTextAlignment(.center).textSelection(.enabled)
            HStack(spacing:14) {
                if !work.plan.enabled.isEmpty { Button("查看源表") { raw=true } }
                if work.plan.pair && work.plan.enabled.count<2 {
                    Button("添加表格") { desk.chooseFiles() }
                }
            }
        }.padding(20).frame(maxWidth:.infinity,maxHeight:.infinity).background(Color.deskBG)
    }

    private var status:some View {
        HStack(spacing:9) {
            if raw,let pick {
                let grid=work.book.grids[pick.id]
                Text("\(grid.lines.count) 行").monospacedDigit()
                Spacer(minLength:4)
                if !pick.included { Text("未勾选") }
                else { Text("拖选区域 · 点行号设表头") }
            } else if let report=work.report {
                switch work.plan.options.mode {
                case .compare:
                    Text(report.count==0 ? "两表内容一致":"新增 \(report.added)   删除 \(report.removed)   变化 \(report.changed)   相同 \(report.same)")
                case .match:
                    Text("匹配 \(report.matched)   未匹配 \(report.unmatched)   对照表剩余 \(report.unused)")
                case .stack,.split:
                    Text("共 \(report.count) 行 · \(report.sheets.count) 张表")
                    if report.duplicates>0 { Text("去重 \(report.duplicates) 行") }
                }
                Spacer(minLength:1)
            }
        }.font(.callout).foregroundStyle(Color.dim).lineLimit(1).minimumScaleFactor(0.86)
            .padding(.horizontal,16).frame(maxWidth:.infinity,alignment:.leading).frame(height:36)
    }
}
