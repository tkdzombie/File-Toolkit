import AppKit
import PDFKit

enum AreaTests {
    @MainActor static func run() async throws {
        let f = try TestFiles()
        let desk = Desk()
        defer { desk.cleanup();f.clean() }
        let file = try SelectionTests.sample(f)
        desk.load([file],as:.organize)
        try await BatchTests.wait(desk)
        let page = desk.pages[0]
        desk.setCorrection("Old complete page",id:page.id)
        desk.setCorrection("Table outside",id:page.id,tablesOnly:true)
        desk.setCrop(CGRect(x:0.03,y:0.016,width:0.70,height:0.9),for:page.id)
        desk.setCorrection("Other correction",id:page.id)
        let saved = desk.pages[0]
        let undo = desk.history.count
        desk.toggleArea()
        try expect(desk.area == Sheet.full,"初次进入默认整页")
        let area = CGRect(x:0.02,y:0.30,width:0.6,height:0.19)
        desk.area = area
        let clip = try desk.areaPage()
        try expect(abs(clip.crop.minX - 0.044)<0.00001 && abs(clip.crop.minY - 0.286)<0.00001 &&
                   abs(clip.crop.width - 0.42)<0.00001 && abs(clip.crop.height - 0.171)<0.00001,
                   "选区按已裁过的原件定位")
        try expect(clip.id == page.id && clip.correction == nil && clip.table == nil && clip.tableCorrection == nil,
                   "不得复用整页旧校对值")
        desk.recognizeArea(table:false)
        try await BatchTests.wait(desk)
        guard let proof = desk.proof else { throw DeskError(desk.error ?? "没有提取校对稿") }
        try expect(proof.area == area && proof.recognized == "材料清单" && !proof.spreadsheet,"只选中文行 \(proof.recognized)")
        desk.applyProof(proof,value:"不允许写回整页",advance:1)
        try expect(desk.pages[0].correction == saved.correction && desk.pendingProof == nil,"不改变原件校对和翻页次序")
        desk.saveAreaProof(proof,value:"物料清单")
        try await BatchTests.wait(desk)
        guard let result = desk.result else { throw DeskError(desk.areaIssue ?? desk.error ?? "无法保存提取结果") }
        try expect(try String(contentsOf:result,encoding:.utf8) == "物料清单" && result.lastPathComponent == "Selection-第1页-选区.txt",
                   "只导出用户校对的选区 \(result.lastPathComponent)")
        try expect(desk.proof == nil && desk.history.count == undo && desk.pages[0].crop == saved.crop &&
                   desk.hasPendingEdits && desk.tool == .organize,"局部导出不能吞掉整份文档的未保存提醒")
        desk.select(1)
        try expect(desk.area == nil && desk.pages[0].correction == saved.correction,"翻页退出，保留整页校对")
        print("OK  selected native text inside existing crop, no stale cells, edited TXT and pending changes")
        desk.reset()
        let image = f("物料.png")
        try TableVisionTests.sample(image)
        desk.load([image],as:.photo)
        try await BatchTests.wait(desk)
        desk.options.paper = .a4
        desk.options.margin = 16
        desk.toggleArea()
        let table = CGRect(x:0.025,y:0.128,width:0.95,height:0.704)
        desk.area = table
        if TableVision.available {
            desk.recognizeArea(table:true)
            try await BatchTests.wait(desk)
            guard let grid = desk.proof else { throw DeskError(desk.error ?? "没有网格") }
            let rows = TextEngine.correctedRows(grid.recognized)
            try expect(grid.area == table && grid.spreadsheet && rows.count == 9 && rows[0].count == 3 &&
                       rows[3][1].isEmpty && rows[3][2] == "15.50" && !grid.recognized.contains("Inventory"),
                       "选区内表格保留空格和数字 \(rows.prefix(4))")
            let value = grid.recognized.replacingOccurrences(of:"15.50",with:"0018.50")
            let tmp = f("已移动.png")
            try FileManager.default.moveItem(at:image,to:tmp)
            desk.saveAreaProof(grid,value:value)
            try await BatchTests.wait(desk)
            try expect(desk.areaIssue != nil && desk.proof != nil && desk.result == nil,"导出失败时保留校对窗口")
            try FileManager.default.moveItem(at:tmp,to:image)
            desk.saveAreaProof(grid,value:value)
            try await BatchTests.wait(desk)
            guard let book = desk.result else { throw DeskError(desk.areaIssue ?? "无法导出选区") }
            let cells = try officePart(book,"xl/worksheets/sheet1.xml")
            try expect(cells.contains("0018.50") && !cells.contains("Inventory") && !cells.contains("r=\"B4\""),
                       "选区工作簿只包含校对后表格")
            try expect(desk.proof == nil && desk.history.isEmpty && desk.area == table && desk.areaOutput == .xlsx,
                       "无损导出且保留原选区")
            print("OK  cropped OCR table, 9 × 3 workbook, empty cell, leading zeroes, file-move retry")
        }
        desk.area = CGRect(x:0.06,y:0.025,width:0.8,height:0.093)
        desk.recognizeArea(table:false,forceOCR:true)
        try await BatchTests.wait(desk)
        guard let header = desk.proof else { throw DeskError(desk.error ?? "标题识别失败") }
        try expect(header.recognized.contains("Inventory") && !header.recognized.contains("424"),"仅识别选区中的标题 \(header.recognized)")
        desk.proof = nil
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        desk.copyArea(to:board)
        board.clearContents()
        board.setString("稍后复制的单号", forType: .string)
        try await BatchTests.wait(desk)
        try expect(board.string(forType: .string) == "稍后复制的单号" && desk.hint?.contains("剪贴板") == true,
                   "选区还在生成图片时应保留用户新复制的内容")
        desk.copyArea(to:board)
        try await BatchTests.wait(desk)
        guard let png = board.data(forType:.png), let img = NSBitmapImageRep(data:png) else {
            throw DeskError(desk.error ?? "无选区图像")
        }
        let ratio = Double(img.pixelsWide)/Double(img.pixelsHigh)
        try expect(abs(ratio-2048*0.8/(2160*0.093)) < 0.06 && board.availableType(from:[.fileURL,.pdf,.string]) == nil,
                   "只拷贝选区像素 \(img.pixelsWide)x\(img.pixelsHigh)")
        desk.quickSave()
        try await BatchTests.wait(desk)
        guard let path = desk.result, path.pathExtension == "png", let stored = NSBitmapImageRep(data:try Data(contentsOf:path)) else {
            throw DeskError(desk.error ?? "选区快捷键应当保存 PNG")
        }
        try expect(img.pixelsWide == stored.pixelsWide && img.pixelsHigh == stored.pixelsHigh &&
                   desk.tool == .photo && desk.pages[0].crop == Sheet.full,"选区取图没有裁掉原页")
        desk.area = CGRect(x:0.7,y:0.6,width:0.5,height:0.4)
        try reject("拒绝超出范围的裁剪") { _ = try desk.areaPage() }
        desk.toggleArea()
        try expect(desk.area == nil,"退出选区")
        print("OK  selected OCR title, private PNG clipboard, save image and invalid bounds")
        desk.reset()
        desk.load([file],as:.organize)
        try await BatchTests.wait(desk)
        let cover = CGRect(x:0.04,y:0.04,width:0.51,height:0.19)
        desk.applyNote(PageNote(kind:.cover,box:cover),on:desk.pages[0].id)
        desk.toggleArea()
        desk.area = CGRect(x:0.045,y:0.05,width:0.47,height:0.17)
        desk.copyArea(to:board)
        try await BatchTests.wait(desk)
        guard let data = board.data(forType:.png), let clipped = NSBitmapImageRep(data:data) else {
            throw DeskError("缺少遮盖后的图片")
        }
        for x in stride(from:0,to:clipped.pixelsWide,by:31) {
            for y in stride(from:0,to:clipped.pixelsHigh,by:31) {
                let value = clipped.colorAt(x:x,y:y)?.usingColorSpace(.sRGB)
                try expect(value?.alphaComponent == 1 && value?.redComponent == 0 && value?.blueComponent == 0 &&
                           value?.greenComponent == 0,"选区图片不能还原遮盖下的任何像素")
            }
        }
        desk.recognizeArea(table:false)
        try await BatchTests.wait(desk)
        try expect(desk.error != nil && desk.proof == nil,"在遮盖区域不应透过图像层读到原文")
        desk.error = nil
        desk.quickSave()
        try await BatchTests.wait(desk)
        try expect(desk.hasPendingEdits && desk.followups.isEmpty,"局部图片另存不授权放弃当前编辑")
        desk.requestHome()
        try expect(desk.confirmReset && !desk.home,"退出需提醒整页改动未保存")
        desk.confirmReset = false
        desk.changeTool(.layout)
        try expect(desk.area == nil && !desk.supportsArea,"切到拼版后不沿用单页的选区")
        print("OK  cover-safe PNG pixels, no hidden text, pending document protection, tool reset")
    }
}
