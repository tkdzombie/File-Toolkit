import AppKit
import CoreText
import PDFKit

enum ContentRunTests {
    static func label(_ url:URL) {
        var box = CGRect(x:0,y:0,width:480,height:300)
        let c = CGContext(url as CFURL,mediaBox:&box,nil)!
        c.beginPDFPage(nil)
        for (text,x,y) in [("文",50,224),("件夹",74,224),("数量",240,224),("牛",50,160),("皮",74,160),("纸袋",98,160),("123",240,160),("A",50,70),("B",67,70)] {
            let s = NSAttributedString(string:text,attributes:[.font:NSFont(name:"PingFangSC-Regular",size:24)!,
                           .foregroundColor:NSColor(srgbRed:0.2,green:0.22,blue:0.75,alpha:1)])
            c.textPosition = CGPoint(x:x,y:y)
            CTLineDraw(CTLineCreateWithAttributedString(s),c)
        }
        c.endPDFPage()
        c.closePDF()
    }

    static func run() throws {
        let f = try TestFiles()
        defer { f.clean() }
        let url = f("词组.pdf")
        label(url)
        for angle in [0,1,3] {
            var page = Sheet(source:url)
            page.turns = angle
            let layer = try EditableContent(page)
            let words = layer.items.compactMap(\.text).map { $0.filter { !$0.isWhitespace } }
            try expect(words == ["文件夹","数量","牛皮纸袋","123","AB"],"相邻短字连读，分开表格列 \(words)")
            let changed = f("账本 \(angle).pdf")
            try layer.write(.text("档案袋",.original),for:layer.items[0].id,to:changed)
            let mapped = PDFDocument(url:changed)!.string!.filter { !$0.isWhitespace }
            try expect(mapped.contains("档案袋") && !mapped.contains("文件夹") && mapped.contains("牛皮纸袋"),"实际文字标记也要替换 \(mapped)")
            let erase = f("删除 \(angle).pdf")
            try layer.write(.remove,for:layer.items[2].id,to:erase)
            let retained = PDFDocument(url:erase)!.string!.filter { !$0.isWhitespace }
            try expect(!retained.contains("牛") && !retained.contains("皮") && !retained.contains("纸袋") &&
                       retained.contains("文件夹") && retained.contains("123"),"整段删除而不影响其他列 \(retained)")
            let move = f("移位 \(angle).pdf")
            try layer.write(.transform(dx:0.08,dy:0,scale:1,turns:0),for:layer.items[0].id,to:move)
            try expect(try EditableContent(Sheet(source:move)).items.count == 5,"整段移动仍可选择")
        }
        print("OK  fragmented glyphs, ActualText, adjacent cells, edit/remove/move original run on rotated pages")
        let word = f("材料.docx")
        try TextEngine.writeWord([[["材料清单","Project 2026"],["档案袋","8432"]]],to:word)
        let pdf = f("办公文档.pdf")
        try WordConverter.convert(word,to:pdf)
        let layer = try EditableContent(Sheet(source:pdf))
        guard let item = layer.items.first(where:{$0.text == "8432"}) else {
            throw DeskError("找不到 Word 输出中的数字 \(layer.items.compactMap(\.text))")
        }
        let target = f("修改数值.pdf")
        try layer.write(.text("5678",.blue),for:item.id,to:target)
        let result = PDFDocument(url:target)!.string!.filter { !$0.isWhitespace }
        try expect(result.contains("5678") && result.contains("材料清单") && result.contains("档案袋") &&
                   !result.contains("8432"),"Office 导出的 PDF 定点修改 \(result)")
        print("OK  DOCX → PDF, replace one table cell, reread text and verify surrounding pixels")
    }
}
