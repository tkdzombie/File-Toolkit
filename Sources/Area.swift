import AppKit

extension Desk {
    var supportsArea:Bool {
        guard !home, !overview, current != nil, let tool else { return false }
        return [.organize,.photo,.word,.text,.docx,.xlsx,.csv,.pptx,.markdown,.rtf,.html,.raster,.extract,.searchable].contains(tool)
    }
    func toggleArea() {
        guard busy == nil, proof == nil, supportsArea else { return }
        window?.makeFirstResponder(nil)
        let start = area == nil
        clearSelection()
        if start { area = Sheet.full }
    }
    func areaPage() throws -> Sheet {
        guard supportsArea, var clip = current, let area, Sheet.full.contains(area),
              area.width > 0, area.height > 0, area.width.isFinite, area.height.isFinite else {
            throw DeskError("请重新框选区域。")
        }
        let parent = clip.crop
        clip.crop = CGRect(x:parent.minX+parent.width*area.minX, y:parent.minY+parent.height*area.minY,
                           width:parent.width*area.width,height:parent.height*area.height).intersection(parent)
        guard !clip.crop.isEmpty, Sheet.full.contains(clip.crop) else { throw DeskError("请重新框选区域。") }
        // Page-level corrections, imported CSV cells and chapter titles all
        // describe the entire source. Never reuse them for a partial export.
        clip.correction = nil
        clip.tableCorrection = nil
        clip.table = nil
        clip.chapter = nil
        return clip
    }
    func recognizeArea(table:Bool,forceOCR:Bool = false) {
        guard busy == nil, proof == nil, let area else { return }
        let clip:Sheet
        do { clip = try areaPage() }
        catch { self.error = error.localizedDescription; return }
        areaIssue = nil
        busy = table ? "正在提取选区表格…" : "正在提取选区文字…"
        Task {
            defer { busy = nil }
            do {
                let value = try await background {
                    let input = try InputSnapshot([clip])
                    let rows = table ? try await TableVision.read(clip,forceOCR:forceOCR) : try TextEngine.rows(clip,forceOCR:forceOCR)
                    try input.validate()
                    let value = rows.map { $0.joined(separator:"\t") }.joined(separator:"\n")
                    guard !value.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else {
                        throw DeskError("选区没有可识别的内容，请扩大范围再试。")
                    }
                    return value
                }
                guard current?.id == clip.id, self.area == area else { return }
                proof = Proof(page:clip,recognized:value,tablesOnly:table,spreadsheet:table,area:area)
            } catch is CancellationError { toast("已停止") }
            catch { self.error = error.localizedDescription }
        }
    }

    func areaJob(_ format:Tool,value:String? = nil) throws -> ExportJob {
        var clip = try areaPage()
        var settings = ExportOptions()
        settings.preserveOffice = false
        switch format {
        case .text,.xlsx:
            guard let value, !value.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else {
                throw DeskError("请先校对识别结果。")
            }
            clip.correction = value
        case .raster:
            settings.format = .png
            settings.pixels = 3600
        default: throw DeskError("不支持此选区格式。")
        }
        return ExportJob(pages:[clip],tool:format,options:settings,originals:originals,areaPageNumber:index+1)
    }
    func saveAreaProof(_ item:Proof,value:String) {
        guard busy == nil, item.area != nil, item.area == area, current?.id == item.id,
              proof?.area == area, proof?.id == item.id else { return }
        areaIssue = nil
        do {
            let job = try areaJob(item.spreadsheet ? .xlsx : .text,value:value)
            let dest = try job.automaticDestination(in:directory)
            busy = "正在保存选区…"
            Task {
                defer { busy = nil }
                do {
                    try await run(job,to:dest,replace:false)
                    proof = nil
                } catch is CancellationError { areaIssue = "已停止，校对内容已保留。" }
                catch { areaIssue = error.localizedDescription }
            }
        } catch { areaIssue = error.localizedDescription }
    }
}

extension Desk {
    func copyArea(to board:NSPasteboard = .general) {
        guard busy == nil, proof == nil, let area else { return }
        let job:ExportJob
        do { job = try areaJob(.raster) }
        catch { self.error = error.localizedDescription; return }
        busy = "正在拷贝选区…"
        Task {
            defer { busy = nil }
            do {
                let data = try await background {
                    let scratch = try Scratch()
                    defer { scratch.clean() }
                    let output = try job.execute(to:scratch.url("clip.png")) { _,_ in }
                    return try Data(contentsOf:output)
                }
                guard self.area == area, current?.id == job.pages.first?.id else { return }
                board.clearContents()
                guard board.setData(data,forType:.png) else { throw DeskError("拷贝失败，请另存为 PNG。") }
                toast("已拷贝选区图片")
            } catch is CancellationError { toast("已停止") }
            catch { self.error = error.localizedDescription }
        }
    }
}
