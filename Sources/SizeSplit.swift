import PDFKit

extension ExportJob {
    /// Work on the same volume as the destination. All candidates, including
    /// parts already accepted for earlier inputs, stay private until every
    /// document has passed the size, count and freshness checks.
    func splitByBytes(_ batches:[[Sheet]],in staging:URL,output:URL,
                      progress:(Int,Int)->Void) throws -> [String] {
        guard sizedParts, (1...1_000_000).contains(options.splitLimitKB) else { throw DeskError("体积上限无效。") }
        let budget = Int64(options.splitLimitKB)*1000
        let invalid = DeskError("拆分结果校验失败，请检查 PDF 和磁盘空间。")
        let fm = FileManager.default
        var names = [String](), done = 0
        for (index,batch) in batches.enumerated() {
            try Task.checkCancellation()
            guard let first = batch.first else { throw invalid }
            progress(done+1,pages.count)
            let base:URL
            let rendered = staging.appendingPathComponent("source-\(index).pdf")
            if let doc = wholeDocument(batch) {
                guard try PDFEngine.openPDF(doc).pageCount == batch.count else { throw invalid }
                base = doc
            } else {
                try render(batch,to:rendered)
                base = rendered
            }
            try Task.checkCancellation()
            let size = Self.bytes(base)
            guard size > 0, CGPDFDocument(base as CFURL)?.numberOfPages == batch.count else { throw invalid }
            if size <= budget {
                let path = Self.available(in:output,name:name(batch,number:0))
                if base == rendered { try fm.moveItem(at:base,to:path) }
                else { try fm.copyItem(at:base,to:path) }
                guard Self.bytes(path) == size, CGPDFDocument(path as CFURL)?.numberOfPages == batch.count else { throw invalid }
                names.append(path.lastPathComponent)
            } else {
                let work = staging.appendingPathComponent("parts-\(index)",isDirectory:true)
                let plan = staging.appendingPathComponent("parts-\(index).txt")
                try LocalPDF.run(["parts",base.path,String(budget),work.path],output:plan,helper:.composer,strict:true)
                if base == rendered { try fm.removeItem(at:rendered) }
                guard Self.bytes(plan) <= Int64(batch.count)*80 else { throw invalid }
                let lines = try String(contentsOf:plan,encoding:.utf8).split(separator:"\n")
                var cursor = 0
                for (piece,line) in lines.enumerated() {
                    try Task.checkCancellation()
                    let fields = line.split(separator:" ")
                    guard fields.count == 3, batch.indices.contains(cursor), let actual = Int64(fields[2]), actual > 0 else {
                        throw invalid
                    }
                    if fields[0] == "large" {
                        guard actual > budget, Int(fields[1]) == cursor else { throw invalid }
                        let label = original(first).lastPathComponent
                        let kb = actual/1000 + (actual%1000 == 0 ? 0 : 1)
                        throw DeskError("“\(label)”所选第 \(cursor+1) 页单独保存约 \(kb) KB，超过上限。请提高上限或先压缩。")
                    }
                    guard actual <= budget, Int(fields[0]) == cursor, let count = Int(fields[1]),
                          count > 0, count <= batch.count-cursor else { throw invalid }
                    let source = work.appendingPathComponent("\(cursor).pdf")
                    let path = Self.available(in:output,name:name([batch[cursor]],number:piece))
                    try autoreleasepool {
                        guard let stamp = try FileStamp(source), stamp.regular, stamp.size == actual,
                              let pdf = CGPDFDocument(source as CFURL), !pdf.isEncrypted, pdf.numberOfPages == count,
                              pdf.page(at:count) != nil else { throw invalid }
                        try fm.moveItem(at:source,to:path)
                        guard Self.bytes(path) == actual else { throw invalid }
                    }
                    names.append(path.lastPathComponent)
                    cursor += count
                    if cursor < batch.count { progress(done+cursor+1,pages.count) }
                }
                guard cursor == batch.count else { throw invalid }
            }
            done += batch.count
            progress(done,pages.count)
        }
        guard done == pages.count, !names.isEmpty else { throw invalid }
        return names
    }
}
