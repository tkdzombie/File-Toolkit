import SwiftUI

struct ReviewList:View {
    @EnvironmentObject private var desk:Desk
    @Environment(\.dismiss) private var dismiss
    @LocalState private var query=""
    @FocusState private var focus:Bool
    let catalog:ReviewIndex
    let filter:ExcerptOptions.Filter

    private func jump(_ item:ReviewIndex.Item) {
        desk.focusReview(item)
        dismiss()
    }

    var body:some View {
        let items=catalog.matching(filter,query:query)
        VStack(alignment:.leading,spacing:9) {
            HStack(spacing:8) {
                Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
                TextField("搜索备注",text:$query).textFieldStyle(.plain).focused($focus)
                    .onSubmit { if let first=items.first { jump(first) } }
                if !query.isEmpty {
                    Button { query="" } label: { Image(systemName:"xmark.circle.fill").foregroundStyle(.secondary) }
                        .buttonStyle(.plain).help("清空搜索")
                }
            }.padding(9).background(Color.pale,in:RoundedRectangle(cornerRadius:9))
            if items.isEmpty {
                Text("没有匹配的批注").foregroundStyle(.secondary)
                    .frame(maxWidth:.infinity,maxHeight:.infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment:.leading,spacing:3) {
                            ForEach(items) { item in
                                if desk.pages.indices.contains(item.row),desk.pages[item.row].id==item.id.page {
                                    let page=desk.pages[item.row]
                                    let selected=desk.excerptFocus?.id==item.id
                                    Button { jump(item) } label: {
                                        VStack(alignment:.leading,spacing:5) {
                                            HStack(spacing:6) {
                                                Text(item.entry.title).foregroundStyle(Color.linkInk)
                                                Text(verbatim:page.sourceLabel(desk.original(page)))
                                                    .lineLimit(1).truncationMode(.middle).foregroundStyle(Color.dim)
                                                Spacer(minLength:0)
                                                Text("第 \(item.row+1) 页").monospacedDigit()
                                            }.font(.caption)
                                            if !item.entry.comment.isEmpty {
                                                Text(verbatim:item.entry.comment).font(.callout).lineLimit(2)
                                                    .multilineTextAlignment(.leading)
                                            }
                                        }
                                        .frame(maxWidth:.infinity,alignment:.leading).padding(9)
                                        .background(selected ? Color.brand.opacity(0.12) : Color.pale.opacity(0.5),
                                                    in:RoundedRectangle(cornerRadius:8)).contentShape(Rectangle())
                                    }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
                                }
                            }
                        }
                    }
                    .onAppear {
                        if let id=desk.excerptFocus?.id { proxy.scrollTo(id,anchor:.center) }
                    }
                }
            }
        }.padding(12).frame(width:314,height:332)
            .onAppear { focus=true }
    }
}
