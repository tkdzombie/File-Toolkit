import AppKit

/// Contains only settings that change the rendered page. Never pass an open
/// password, a confirmation field or the complete export job to the renderer.
struct DeliveryRendering:Equatable {
    let quality:PDFImageQuality
    let imageOnly:Bool
    let visibleOnly:Bool

    func render(_ r:RenderRequest) throws -> NSImage {
        let scratch = try Scratch()
        defer { scratch.clean() }
        let base = scratch.url("page.pdf")
        if let layout = r.layout {
            try layout.write(r.pages,to:base,only:r.position-1,visibleOnly:visibleOnly)
        } else if let cards = r.cards {
            try cards.write(r.pages,to:base,only:r.position-1)
        } else {
            try PDFEngine.export(r.pages,to:base,paper:r.paper,margin:r.margin,join:r.join,gap:r.gap,visibleOnly:visibleOnly)
        }
        try Task.checkCancellation()
        var o = ExportOptions()
        o.delivery.style = PDFStyle(quality:quality,imageOnly:imageOnly)
        if let mark = r.mark { o.mark = mark; o.delivery.marked = true }
        let file:URL
        if o.delivery.active {
            file = scratch.url("proof.pdf")
            try ExportJob(pages:r.pages,tool:.organize,options:o,originals:[:])
                .deliver(base,to:file,printing:true,position:r.position,total:r.total)
        } else { file = base }
        return try PDFEngine.preview(Sheet(source:file),maxPixels:r.pixels)
    }
}

extension ExportJob {
    /// The navigator counts every output page. The printed number starts
    /// afresh within each file and follows imposition, splitting or joining.
    func deliveryPreview(focus:UUID,position:Int?) -> PagedPreview? {
        guard tool.supportsDelivery, !pages.isEmpty, position ?? 0 >= 0 else { return nil }
        let style = options.delivery.style
        func make(_ r:RenderRequest,number:Int,total:Int,focus:UUID?) -> PagedPreview {
            var request = r
            request.pixels = 1400
            request.mark = options.delivery.marked && options.mark.usable ? options.mark:nil
            request.delivery = DeliveryRendering(quality:style.quality,imageOnly:style.imageOnly,
                                                  visibleOnly:options.clipToPixels && tool.supportsClip)
            return PagedPreview(number:number,total:total,focus:focus,request:request)
        }
        if tool.paged {
            guard let proof = pagedPreview(focus:focus,position:position) else { return nil }
            return make(proof.request,number:proof.number,total:proof.total,focus:proof.focus)
        }
        if tool == .slice && !options.slice.valid { return nil }
        let step = tool == .slice ? options.slice.frames.count:1
        let batches = groups
        let total = pages.count * step
        var start = 0
        for group in batches {
            let amount = group.count * step
            let n = position.map { $0-start } ?? group.firstIndex(where:{ $0.id == focus }).map { $0*step }
            if let n, (0..<amount).contains(n) {
                var page = group[n / step]
                var request = RenderRequest(pages:[page],paper:options.paper,margin:options.margin,
                                            position:n+1,total:amount)
                if tool == .slice {
                    guard let slices = try? options.slice.divide([page]) else { return nil }
                    // Retain stable IDs so editing an unrelated setting won't rerender.
                    page.crop = slices[n % step].crop
                    request = RenderRequest(pages:[page],position:n+1,total:amount)
                }
                return make(request,number:start+n,total:total,focus:page.id)
            }
            start += amount
        }
        return position == nil ? deliveryPreview(focus:focus,position:0):nil
    }
}
