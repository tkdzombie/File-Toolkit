import Foundation

extension Imported {
    // A drop onto the tool can be completed without a layout engine. Full
    // page previews are loaded on demand when the user chooses Adjust.
    static func officeOriginals(_ files:[URL]) throws -> Self {
        var result=Self()
        for file in files {
            try Task.checkCancellation()
            guard OfficeParts.extensions.contains(file.pathExtension.lowercased()),
                  let stamp=try FileStamp(file),stamp.regular else {
                throw DeskError("请选择本机的 DOCX、XLSX 或 PPTX 原件。")
            }
            guard result.originals[file]==nil else { continue }
            _=try OfficeParts(file)
            var page=Sheet(source:file)
            page.revision=stamp
            page.sourcePageCount=1
            result.originals[file]=file
            result.pages.append(page)
        }
        return result
    }
}

extension ExportJob {
    func validateSlim() throws {
        guard options.slim.valid else { throw DeskError("请选择 1 到 1000000 KB 的上限。") }
        guard !pages.isEmpty,pages.allSatisfy({ officeOutput($0) != nil }) else {
            throw DeskError("请导入 DOCX、XLSX 或 PPTX 原件。")
        }
        guard options.range.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,
              bySource.allSatisfy({ nativeOffice($0) != nil }) else {
            throw DeskError("瘦身会保留完整原件的排版。请清除选页或撤销页面调整。")
        }
    }
}

extension Desk {
    func adjustResult() {
        guard quickResult,busy==nil else { return }
        if tool == .officeSlim,pages.first?.isPDF==false {
            load(pages.map(original),as:.officeSlim)
        } else { quickResult=false }
    }
}
