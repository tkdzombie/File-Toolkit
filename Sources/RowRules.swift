import SwiftUI

struct RowRules:View {
    @EnvironmentObject private var desk:Desk
    @LocalState private var columnsOpen=false
    let work:RowWorkspace
    let showIssue:Bool
    private var plan:RowPlan { work.plan }
    private var rules:RowOptions { plan.options }
    private var mode:RowOptions.Mode { rules.mode }
    private var amber:Color { .paper(0x99500A,0xF5BA71) }

    private func setting<T>(_ path:WritableKeyPath<RowOptions,T>) -> Binding<T> {
        Binding(get:{ rules[keyPath:path] },set:{ value in desk.changeRows { $0.options[keyPath:path]=value } })
    }
    var body:some View {
        VStack(spacing:0) {
            ScrollView {
                VStack(alignment:.leading,spacing:16) {
                    Picker("表格操作",selection:setting(\.mode)) {
                        ForEach(RowOptions.Mode.allCases,id:\.self) { item in Text(item.rawValue).tag(item) }
                    }.pickerStyle(.segmented).labelsHidden()
                    if plan.pair { pairedControls }
                    else {
                        if mode == .split { splitControls }
                        if mode == .stack { Toggle("同名表分别汇总",isOn:setting(\.bySheet)) }
                        commonControls
                    }
                    if plan.divides {
                        Picker("保存方式",selection:Binding(get:{ plan.separate },set:{ desk.separateRows($0) })) {
                            Text("同一工作簿").tag(false)
                            Text("独立文件").tag(true)
                        }.pickerStyle(.segmented).labelsHidden().accessibilityLabel("保存方式")
                    }
                    if let report=work.report {
                        notices(report)
                    } else if showIssue,let issue=work.issue {
                        Label(issue,systemImage:"exclamationmark.circle").foregroundStyle(amber).font(.callout)
                            .fixedSize(horizontal:false,vertical:true)
                    }
                }.frame(maxWidth:.infinity,alignment:.leading).toggleStyle(.checkbox)
                    .padding(.horizontal,15).padding(.vertical,16)
            }
            Divider()
            footer
        }
    }

    private var commonControls:some View {
        VStack(alignment:.leading,spacing:12) {
            Toggle("缺列补空",isOn:setting(\.widen))
                .help("按表头对齐每一列，保留来源不同的列")
            Toggle("整行去重",isOn:setting(\.deduplicate))
                .help("保留第一次出现的相同行，再加来源")
            Toggle("附加来源",isOn:setting(\.source))
                .help("末尾新增文件名、工作表和原行号")
            Toggle("略过重复表头",isOn:setting(\.skipTitles))
        }
    }
    private var splitControls:some View {
        VStack(alignment:.leading,spacing:12) {
            Picker("拆分方式",selection:Binding(get:{ rules.every != nil },set:{ active in
                desk.changeRows { $0.options.every=active ? 100:nil }
            })) {
                Text("按列值").tag(false)
                Text("按行数").tag(true)
            }.pickerStyle(.segmented).labelsHidden()
            if let count=rules.every {
                HStack(spacing:8) {
                    Text("每份")
                    IntegerField("100",value:Binding(get:{ count },set:{ n in desk.changeRows { $0.options.every=n } }))
                        .textFieldStyle(.roundedBorder).controlSize(.large).frame(width:86).accessibilityLabel("每份行数")
                    Text("行")
                }
            } else {
                column("分类列",fields:work.left,selection:setting(\.key))
                Toggle("忽略首尾空格和大小写",isOn:setting(\.relaxed)).help("同时忽略全半角差异")
            }
        }
    }
    private func column(_ title:String,fields:[String],selection:Binding<String>) -> some View {
        HStack(spacing:7) {
            Text(title).foregroundStyle(Color.dim).fixedSize()
            Picker(title,selection:selection) {
                if !fields.contains(selection.wrappedValue) { Text("选择列").tag(selection.wrappedValue) }
                ForEach(fields,id:\.self) { name in Text(name).lineLimit(1).tag(name) }
            }.disabled(fields.isEmpty).labelsHidden().frame(maxWidth:.infinity).controlSize(.large)
        }
    }
    private var pairedControls:some View {
        VStack(alignment:.leading,spacing:12) {
            HStack {
                Button { desk.swapRowSides() } label:{
                    Label("交换两表",systemImage:"arrow.up.arrow.down")
                }.buttonStyle(.link).disabled(plan.enabled.count != 2)
                Spacer(minLength:5)
                Button("加匹配列") { desk.appendRowCriterion() }.buttonStyle(.link)
                    .disabled(plan.enabled.count != 2 || rules.criteria.count>=7 ||
                              min(work.left.count,work.right.count)<=rules.criteria.count+1)
            }
            column(mode == .match ? "主表":"原表",fields:work.left,selection:setting(\.key))
            column(mode == .match ? "对照":"新表",fields:work.right,selection:setting(\.otherKey))
            ForEach(rules.criteria.indices,id:\.self) { n in
                HStack(spacing:6) {
                    pairField(n,left:true)
                    Image(systemName:"equal").font(.caption).foregroundStyle(Color.dim)
                    pairField(n,left:false)
                    Button {
                        desk.changeRows { plan in
                            if plan.options.criteria.indices.contains(n) { plan.options.criteria.remove(at:n) }
                        }
                    } label:{ Image(systemName:"minus.circle").foregroundStyle(Color.dim) }
                        .buttonStyle(.plain).accessibilityLabel("移除第 \(n+2) 个匹配列")
                }
            }
            if mode == .match { returnColumns }
            else {
                Toggle("逐项列出差异",isOn:setting(\.compact))
                    .help("每项改动一行，新增和删除也按字段列出")
                Toggle("仅核对同名列",isOn:setting(\.common))
                Toggle("保留相同项",isOn:setting(\.keepSame))
            }
            Toggle("忽略首尾空格和大小写",isOn:setting(\.relaxed))
                .help("仅匹配列生效，含全半角差异")
            Toggle("略过重复表头",isOn:setting(\.skipTitles))
        }
    }

    private func pairField(_ n:Int,left:Bool) -> some View {
        let key:WritableKeyPath<RowOptions.Criterion,String>=left ? \.left:\.right
        let used=left ? rules.leftKeys:rules.rightKeys
        let value=rules.criteria.indices.contains(n) ? rules.criteria[n][keyPath:key]:""
        let options=(left ? work.left:work.right).filter { !used.contains($0) || $0==value }
        return Picker("第 \(n+2) 个匹配列 · "+(left ? "第一张表":"第二张表"),selection:Binding(get:{ value },set:{ name in
            desk.changeRows { plan in
                if plan.options.criteria.indices.contains(n) { plan.options.criteria[n][keyPath:key]=name }
            }
        })) {
            if !options.contains(value) { Text("选择列").tag(value) }
            ForEach(options,id:\.self) { title in Text(title).tag(title) }
        }.labelsHidden().frame(maxWidth:.infinity)
    }

    private var returnColumns:some View {
        let possible=work.right.filter { !rules.rightKeys.contains($0) }
        let selected=rules.extra ?? Set(possible)
        return Button {
            columnsOpen=true
        } label: {
            HStack {
                Text("取回列  \(selected.count)/\(possible.count)")
                Spacer()
                Image(systemName:"checklist")
            }.frame(maxWidth:.infinity)
        }.controlSize(.large).disabled(possible.isEmpty)
        .popover(isPresented:$columnsOpen,arrowEdge:.leading) {
            VStack(alignment:.leading,spacing:11) {
                HStack {
                    Button("全选") { desk.changeRows { $0.options.extra=nil } }.buttonStyle(.link)
                    Button("清空") { desk.changeRows { $0.options.extra=[] } }.buttonStyle(.link)
                    Spacer()
                    Button("完成") { columnsOpen=false }
                }
                Divider()
                ScrollView {
                    LazyVStack(alignment:.leading,spacing:10) {
                        ForEach(possible,id:\.self) { name in
                            Toggle(name,isOn:Binding(get:{ selected.contains(name) },set:{ on in
                                desk.changeRows { plan in
                                    var fields=plan.options.extra ?? Set(possible)
                                    if on { fields.insert(name) } else { fields.remove(name) }
                                    plan.options.extra=fields
                                }
                            })).toggleStyle(.checkbox).lineLimit(1).help(name)
                        }
                    }
                }.frame(height:CGFloat(min(10,possible.count))*30)
            }.frame(width:220).padding(15)
        }
    }

    @ViewBuilder private func notices(_ report:RowReport) -> some View {
        if report.skipped || report.formulas>0 || report.errors>0 || !report.omitted.isEmpty {
            Divider()
            VStack(alignment:.leading,spacing:10) {
                if report.formulas>0 {
                    Toggle("使用已存计算值",isOn:Binding(get:{ plan.values },set:{ desk.allowRowValues($0) }))
                    Text("\(report.formulas) 个公式 · 不重算").font(.caption).foregroundStyle(amber)
                }
                if report.errors>0 { Text("\(report.errors) 个错误值").font(.caption).foregroundStyle(amber) }
                if !report.omitted.isEmpty {
                    Text("未核对 "+report.omitted.joined(separator:"、")).lineLimit(2).font(.caption).foregroundStyle(amber)
                        .help(report.omitted.joined(separator:"、"))
                }
                let lines=notes(report)
                if !lines.isEmpty {
                    Text(lines.joined(separator:"\n")).font(.caption).foregroundStyle(Color.dim).lineSpacing(4)
                        .fixedSize(horizontal:false,vertical:true)
                }
            }
        }
    }
    private func notes(_ r:RowReport) -> [String] {
        var rows=[String]()
        if r.hiddenColumns>0 || r.hiddenRows>0 { rows.append("略过隐藏 \(r.hiddenRows) 行 · \(r.hiddenColumns) 列") }
        if r.hiddenCells>0 { rows.append("略过 \(r.hiddenCells) 个隐藏值") }
        if r.outside>0 { rows.append("区域外 \(r.outside) 行") }
        if r.partial>0 { rows.append("\(r.partial) 行仅取部分列") }
        if r.repeated>0 { rows.append("略过 \(r.repeated) 行重复表头") }
        return rows
    }

    private var footer:some View {
        let label=plan.files ? "导出 \(work.report?.sheets.count ?? 0) 份":mode.rawValue+"并保存"
        return VStack(spacing:12) {
            HStack(spacing:4) {
                DestinationPicker()
                Spacer(minLength:2)
                Text("XLSX").font(.callout.weight(.medium)).foregroundStyle(Color.dim)
            }
            HStack(spacing:4) {
                Button { desk.quickSave() } label: {
                    Text(label).frame(maxWidth:.infinity).lineLimit(1)
                }.buttonStyle(FilledButton()).help("保存副本 ⌘S")
                IconButton("square.and.arrow.up","另存为 ⇧⌘S") { desk.chooseOutput() }
            }.disabled(!work.ready)
        }.padding(15)
    }
}
