import Foundation

struct PagedPreview {
    let number: Int    // Zero-based across all output groups
    let total: Int
    let focus: UUID?
    let request: RenderRequest
}

extension ExportJob {
    func pagedPreview(focus: UUID, position: Int?) -> PagedPreview? {
        guard tool.paged, !pages.isEmpty else { return nil }
        if tool == .visual {
            guard let pair = comparisonSides else { return nil }
            let index = position ?? pair.left.firstIndex(where:{ $0.id == focus }) ??
                pair.right.firstIndex(where:{ $0.id == focus }) ?? 0
            guard (0..<pair.count).contains(index) else { return nil }
            let page = pair.left.indices.contains(index) ? pair.left[index] : pair.right[index]
            let request = RenderRequest(pages:pages,pixels:2500,position:index+1,total:pair.count,
                                        visual:pair,tolerance:options.compare.tolerance)
            return PagedPreview(number:index,total:pair.count,focus:page.id,request:request)
        }
        let batches = groups
        if tool.composite {
            let index = position ?? batches.firstIndex { pages in pages.contains { $0.id == focus } } ?? 0
            guard batches.indices.contains(index), let first = batches[index].first else { return nil }
            let request = RenderRequest(pages:batches[index],pixels:3600,paper:options.paper,
                                        margin:options.margin,join:options.join,gap:options.gap)
            return PagedPreview(number:index,total:batches.count,focus:first.id,request:request)
        }
        var output = 0, chosen: (num:Int, focus:UUID?, request:RenderRequest)?
        for group in batches {
            let plan: [[Int]]
            if tool == .layout { plan = options.layout.plan(group.count).map { $0.compactMap { $0 } } }
            else { plan = options.cards.layout(group.count).map { $0.map(\.index) } }
            let here = group.firstIndex(where:{ $0.id == focus })
            var offset: Int?
            if let position {
                if plan.indices.contains(position-output) { offset = position-output }
            } else if let here { offset = plan.firstIndex(where:{ $0.contains(here) }) }
            if let offset {
                let id = plan[offset].first.map { group[$0].id }
                let request = RenderRequest(pages:group,pixels:2100,position:offset+1,total:plan.count,
                                            layout:tool == .layout ? options.layout : nil,
                                            cards:tool == .cards ? options.cards : nil)
                chosen = (output+offset,id,request)
            }
            output += plan.count
        }
        if let chosen { return PagedPreview(number:chosen.num,total:output,focus:chosen.focus,request:chosen.request) }
        if position == nil && output > 0 { return pagedPreview(focus:focus,position:0) }
        return nil
    }
}

extension Desk {
    func showProofSide(_ index:Int) {
        guard let current, let task = try? job(editingDelivery:true), let item = task.pagedPreview(focus:current.id,position:index) else { return }
        if let id = item.focus { selected = id }
        proofIndex = index
    }
}

extension Desk {
    private var navigationProof: PagedPreview? {
        guard !overview, tool?.paged == true, let current else { return nil }
        return (try? job(editingDelivery:true))?.pagedPreview(focus:current.id,position:proofIndex)
    }
    @discardableResult func jumpTo(_ text:String) -> Bool {
        guard !home, busy == nil, text.utf8.count <= 64 else { return false }
        let digits = text.trimmingCharacters(in:.whitespacesAndNewlines).folding(options:.widthInsensitive,locale:nil)
        guard digits.utf8.allSatisfy({ (48...57).contains($0) }), let n = Int(digits), n > 0 else { return false }
        if let proof = navigationProof {
            guard n <= proof.total else { return false }
            showProofSide(n-1)
        } else {
            guard n <= pages.count else { return false }
            select(n-1)
        }
        return true
    }
    func turnPreview(by delta:Int) {
        guard delta == 1 || delta == -1, !home, busy == nil else { return }
        if let proof = navigationProof {
            showProofSide(proof.number+delta)
        } else { select(index+delta) }
    }
    static func limitedZoom(_ factor:CGFloat) -> CGFloat { min(12,max(1,factor)) }
    func zoomBy(_ factor:CGFloat) {
        guard !home, !overview, busy == nil, factor.isFinite, factor > 0 else { return }
        zoom = Self.limitedZoom(zoom*factor)
    }
}
