import Foundation
import PDFKit

enum PDFImageQuality:String,Codable,CaseIterable {
    case original = "原质量", high = "高清", standard = "标准", compact = "省空间"
    var level:Int? {
        switch self {
        case .original:return nil
        case .high:return 0
        case .standard:return 1
        case .compact:return 2
        }
    }
    var edge:Int {
        switch self {
        case .original:return 3600
        case .high:return 3200
        case .standard:return 2200
        case .compact:return 1400
        }
    }
}

/// Only non-sensitive switches are eligible for an opt-in drag preset.
struct PDFStyle:Equatable,Codable {
    var quality = PDFImageQuality.original
    var imageOnly = false
    var clearProperties = false
}

struct PDFDelivery:Equatable {
    var style = PDFStyle()
    var marked = false
    var secure = false
    var active:Bool { self != PDFDelivery() }
}

extension Tool {
    var supportsDelivery:Bool {
        [.word,.photo,.organize,.edit,.crop,.annotate,.join,.cards,.slice,.layout].contains(self)
    }
}

extension ExportJob {
    var protectsOutput:Bool { tool == .protect || (tool.supportsDelivery && options.delivery.secure) }
    var deliveryIssue:String? {
        guard tool.supportsDelivery, options.delivery.active else { return nil }
        if options.delivery.marked {
            if let issue=options.mark.numberIssue { return issue }
            if !options.mark.usable { return "请填写水印、页码或页眉页脚。" }
            if options.mark.skipCover && !groups.contains(where:{outputCount($0) > 1}) {
                return "每份都只有一页，请关闭“跳过封面”。"
            }
        }
        return options.delivery.secure ? options.passwordIssue:nil
    }

    /// Output effects run inside the existing unpublished transaction.
    /// Watermarks precede rasterization, and only the final copy is encrypted.
    func deliver(_ source:URL,to output:URL,printing:Bool = false,position:Int? = nil,total:Int? = nil) throws {
        let settings = options.delivery
        let style = settings.style
        let scratch = try Scratch()
        defer { scratch.clean() }
        var current = source
        func stage(_ name:String,_ apply:(URL,URL) throws -> Void) throws {
            try Task.checkCancellation()
            let next = scratch.url(name + ".pdf")
            try apply(current,next)
            try Task.checkCancellation()
            if current != source { try? FileManager.default.removeItem(at:current) }
            current = next
        }
        if settings.marked {
            try stage("marked") { input,out in
                try PDFEffects.mark(input,to:out,options:options.mark,previewIndex:position,previewTotal:total)
            }
        }
        if style.imageOnly {
            try stage("scan") { input,out in
                let sheets = try PDFEngine.load(input)
                try NoteExport.rasterize(sheets,to:out,edge:style.quality.edge)
            }
        }
        if let level = style.quality.level {
            try stage("compressed") { try PDFEffects.compress($0,to:$1,level:level,imageEdge:style.quality.edge) }
        }
        if style.clearProperties && !printing {
            try stage("clean") { try LocalPDF.clean($0,to:$1) }
        }
        try Task.checkCancellation()
        if settings.secure && !printing { try LocalPDF.protect(current,to:output,options:options) }
        else if current == source { try FileManager.default.copyItem(at:current,to:output) }
        else { try FileManager.default.moveItem(at:current,to:output) }
    }
}

struct DeliveryDraft:Identifiable {
    let id = UUID()
    let initial:ExportOptions
    let tool:Tool
    let pages:[Sheet]
    let focus:UUID
    let position:Int?
    let shortcut:Tool?
    func proof(_ value:ExportOptions) -> ExportJob {
        ExportJob(pages:pages,tool:tool,options:value,originals:[:])
    }
}

extension Desk {
    func openDelivery(enabling shortcut:Tool? = nil) {
        guard canReceive, !home, busy == nil, area == nil, let tool, tool.supportsDelivery, let current else { return }
        window?.makeFirstResponder(nil)
        do {
            let task = try job(editingDelivery:true)
            var value = task.options
            if shortcut == .mark { value.delivery.marked = true }
            if shortcut == .protect { value.delivery.secure = true }
            deliveryDraft = DeliveryDraft(initial:value,tool:tool,pages:task.pages,focus:current.id,
                                          position:proofIndex,shortcut:shortcut)
        } catch { self.error = error.localizedDescription }
    }
    func finishDelivery(_ id:UUID,value:ExportOptions,export:Bool) {
        guard let draft = deliveryDraft, draft.id == id, draft.tool == tool,
              draft.proof(value).deliveryIssue == nil else { return }
        var updated = options
        updated.delivery = value.delivery
        updated.mark = value.mark
        updated.password = value.delivery.secure ? value.password : ""
        updated.confirmation = value.delivery.secure ? value.confirmation : ""
        options = updated
        exportOnDismiss = export
        deliveryDraft = nil
    }
    func resumeAfterDelivery() {
        guard exportOnDismiss, deliveryDraft == nil else { return }
        exportOnDismiss = false
        quickSave()
    }
}
