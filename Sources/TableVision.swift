import AppKit
import Vision

enum TableVision {
    static var available:Bool {
        if #available(macOS 26,*) {return true}
        return false
    }
    static func read(_ page:Sheet,forceOCR:Bool = false) async throws -> [[String]] {
        try Task.checkCancellation()
        guard #available(macOS 26,*) else { throw DeskError("仅表格识别需要 macOS 26 或更高版本。") }
        let raster = try autoreleasepool {
            let preview = try PDFEngine.preview(page,maxPixels:2048)
            guard let image = preview.cgImage(forProposedRect:nil,context:nil,hints:nil) else { throw DeskError("无法读取表格图像。") }
            return image
        }
        var request = RecognizeDocumentsRequest()
        request.barcodeDetectionOptions.enabled = false
        request.textRecognitionOptions.recognitionLanguages = ["zh-Hans","en-US","zh-Hant"].map { Locale.Language(identifier:$0) }
        let observations = try await request.perform(on:raster)
        try Task.checkCancellation()
        let native = forceOCR ? nil : try? TableText(page)
        try Task.checkCancellation()
        var result = [[String]]()
        for observation in observations {
            for table in observation.document.tables {
                try Task.checkCancellation()
                let rows = table.rows, columns = table.columns.count
                guard rows.count > 0 && columns > 0 else {continue}
                guard columns <= 16_384, rows.count <= 2_000_000/columns else { throw DeskError("表格太大，请分区识别。") }
                var values = [[String]](repeating:[String](repeating:"",count:columns),count:rows.count)
                var cells = [TableText.Cell]()
                for row in rows {
                    for cell in row {
                        let y = cell.rowRange.lowerBound, x = cell.columnRange.lowerBound
                        guard values.indices.contains(y), values[y].indices.contains(x) else {
                            throw DeskError("表格行列无法定位，请切换为全部内容。")
                        }
                        let raw = cell.content.text.transcript.components(separatedBy:.newlines.union(.init(charactersIn:"\t")))
                            .filter { !$0.isEmpty }.joined(separator:" ").trimmingCharacters(in:.whitespacesAndNewlines)
                        values[y][x] = ChineseText.readable(raw)
                        if rows.count * columns <= 50_000, cell.rowRange.count == 1, cell.columnRange.count == 1 {
                            let rect = cell.content.boundingRegion.boundingBox.verticallyFlipped().cgRect
                            cells.append(TableText.Cell(row:y,column:x,box:rect))
                        }
                    }
                }
                if let checked = try? native?.reconcile(values,in:cells) { values = checked }
                try Task.checkCancellation()
                if let scanned = try? UnitOCR.read(values,in:cells,image:raster) { values = scanned }
                try Task.checkCancellation()
                if !values.contains(where: { $0.contains(where:{ !$0.isEmpty }) }) {continue}
                if !result.isEmpty {result.append([])}
                result.append(contentsOf:values)
            }
        }
        if result.isEmpty {throw DeskError("未检测到表格。请选择有表格的页面，或切换为全部内容。")}
        return result
    }
}

extension ExportJob {
    var tablesOnly:Bool { (tool == .xlsx || tool == .csv) && options.worksheets.tablesOnly }
    func preparingTables(progress:@Sendable (Int,Int)->Void) async throws -> Self {
        guard tablesOnly else {return self}
        let before = try InputSnapshot(pages)
        var prepared = self
        for (i,page) in pages.enumerated() {
            try Task.checkCancellation()
            progress(i+1,pages.count)
            if let corrected = page.tableCorrection {
                let rows = TextEngine.correctedRows(corrected)
                guard rows.contains(where: { $0.contains(where: { !$0.isEmpty }) }) else {throw DeskError("第 \(i+1) 页表格为空。")}
                prepared.tableRows[page.id] = rows
            } else {
                do { prepared.tableRows[page.id] = try await TableVision.read(page,forceOCR:options.forceOCR) }
                catch is CancellationError { throw CancellationError() }
                catch { throw DeskError("“\(original(page).lastPathComponent)”第 \(page.originalIndex+1) 页，\(error.localizedDescription)") }
            }
        }
        try before.validate()
        return prepared
    }
}
