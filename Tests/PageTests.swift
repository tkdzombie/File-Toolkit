import AppKit
import PDFKit

enum PageTests {
    @MainActor static func run() async throws {
        let f = try TestFiles()
        defer { f.clean() }
        let doc = try f.pdf("材料.pdf", pages: 5)
        let controller = ToolkitApplication()
        let desk = controller.desk
        defer { desk.cleanup() }
        desk.load([doc])
        try await BatchTests.wait(desk)
        let ids = desk.pages.map(\.id)
        desk.clickPage(2, modifiers: .shift)
        try expect(try desk.job().pages.map(\.id) == Array(ids.prefix(3)), "Shift 连选")
        desk.clickPage(1, modifiers: .command)
        try expect(try desk.job().pages.map(\.id) == [ids[0], ids[2]], "Command 取消单页")
        desk.rotateRange()
        try expect(desk.pages.map(\.turns) == [1,0,1,0,0], "仅旋转所选页")
        do {
            _ = NSApplication.shared
            let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 260, height: 80),
                                  styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            controller.window = window
            let editor = NSTextView(frame: window.contentView!.bounds)
            editor.allowsUndo = false
            window.contentView?.addSubview(editor)
            defer { window.close(); controller.window = nil }
            try expect(window.makeFirstResponder(editor) && window.firstResponder === editor, "名称编辑框应获得焦点")
            let undo = NSMenuItem(title: "撤销", action: #selector(ToolkitApplication.undoPage), keyEquivalent: "z")
            let redo = NSMenuItem(title: "重做", action: #selector(ToolkitApplication.redoPage), keyEquivalent: "z")
            controller.undoPage()
            try expect(desk.pages.map(\.turns) == [1,0,1,0,0] && !controller.validateMenuItem(undo),
                       "名称输入没有可撤销操作时，不能撤销页面旋转")
            desk.undo()
            controller.redoPage()
            try expect(desk.pages.allSatisfy { $0.turns == 0 } && !controller.validateMenuItem(redo),
                       "输入框没有重做操作时不能重做文档修改")
            try expect(window.makeFirstResponder(nil) && controller.validateMenuItem(redo), "退出输入框时恢复页面菜单")
            controller.redoPage()
            try expect(desk.pages.map(\.turns) == [1,0,1,0,0], "退出输入框可重做页面旋转")
        }
        desk.undo()
        try expect(desk.pages.allSatisfy { $0.turns == 0 }, "撤销旋转")
        desk.redo()
        try expect(desk.pages.map(\.turns) == [1,0,1,0,0], "重做旋转")
        desk.removeRange()
        try expect(desk.pages.map(\.index) == [1,3,4] && desk.options.range.isEmpty, "批量移除")
        desk.undo()
        try expect(try desk.job().pages.map(\.id) == [ids[0], ids[2]], "撤销时恢复页码")
        desk.duplicate(ids[0])
        try expect(desk.pages.map(\.index) == [0,0,1,2,3,4] && Set(desk.pages.map(\.id)).count == 6, "复制页保留独立身份")
        try expect(desk.future.isEmpty, "新操作后取消旧的重做分支")
        desk.reverseOrder()
        try expect(desk.pages.map(\.index) == [4,3,2,1,0,0], "倒序")
        let output = try desk.job().execute(to: f("重新排版.pdf")) { _, _ in }
        let arranged = PDFDocument(url: output)!
        try expect(arranged.page(at: 0)?.string?.contains("第 5 页") == true &&
                   arranged.page(at: 4)?.string?.contains("第 1 页") == true &&
                   arranged.page(at: 5)?.string?.contains("第 1 页") == true, "回读复制页及次序")
        print("OK  range editing, independent duplicates, reverse, undo, redo and branch")
        desk.reset()
        let blank = try f.pdf("空白.pdf") { _, _ in }
        let faint = try f.pdf("浅色小字.pdf") { ctx, _ in
            ctx.setFillColor(CGColor(gray: 0.90, alpha: 1))
            ctx.fill(CGRect(x: 50, y: 98, width: 6, height: 3))
        }
        desk.load([blank, faint, doc])
        try await BatchTests.wait(desk)
        desk.rotate(desk.pages[2].id)
        desk.filterPages(.landscape)
        try await BatchTests.wait(desk)
        try expect(desk.options.range == "3", "旋转后匹配横向")
        desk.filterPages(.portrait)
        try await BatchTests.wait(desk)
        try expect(desk.options.range == "1-2,4-7", "竖向匹配")
        desk.filterPages(.blank)
        try await BatchTests.wait(desk)
        try expect(desk.options.range == "1" && desk.pages.count == 7, "仅选中空白页，包括淡字的页面不能自动移除")
        desk.invertRange()
        try expect(desk.options.range == "2-7", "反选")
        desk.insertBlank(after: desk.pages[2].id)
        try expect(desk.pages.count == 8 && desk.index == 3, "插入空白页")
        let inserted = try desk.job().execute(to: f("带空页.pdf")) { _, _ in }
        let pdf = PDFDocument(url: inserted)!
        try expect(pdf.pageCount == 8 && (pdf.page(at: 3)?.string ?? "").isEmpty, "回读空页")
        try expect(pdf.page(at: 3)?.bounds(for: .mediaBox).size == CGSize(width: 500, height: 360), "空白页继承当前可见宽高")
        desk.undo()
        try expect(desk.pages.count == 7 && desk.options.range == "2-7", "撤销空页")
        print("OK  page orientation, cautious blank detection, insert and invert")
    }
}
