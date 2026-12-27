import AppKit
import PDFKit

enum PresetTests {
    @MainActor static func run() async throws {
        let f = try TestFiles()
        defer { f.clean() }
        let a = try f.pdf("合同.pdf",pages:5)
        let key = "FileToolkit.tests." + UUID().uuidString
        let defaults = UserDefaults(suiteName:key)!
        defer { defaults.removePersistentDomain(forName:key) }
        let desk = Desk(presetStore:defaults)
        defer { desk.cleanup() }
        desk.load([a],as:.layout)
        try await BatchTests.wait(desk)
        desk.options.layout = LayoutOptions(pattern:.four,paper:.a3,margin:20,gap:2,border:true)
        desk.options.range = "1,4"
        desk.options.password = "DontPersistMe"
        desk.options.mark.text = "Sensitive-Logo"
        desk.options.mark.logo = Data("imageOfSignature".utf8)
        desk.savePreset()
        try expect(desk.presets[.layout] != nil,"记录排版参数")
        for data in (defaults.persistentDomain(forName:key) ?? [:]).values.compactMap({ $0 as? Data }) {
            let raw = String(decoding:data,as:UTF8.self)
            try expect(!["DontPersist","Sensitive","imageOfSignature","1,4",a.path,"password","logo","mark"].contains(where:{ raw.contains($0) }),"泄露了文档内容或密码")
        }
        let next = Desk(presetStore:defaults)
        defer { next.cleanup() }
        next.receive([a],as:.layout)
        try await BatchTests.wait(next)
        guard let result = next.result, let document = PDFDocument(url:result) else { throw DeskError(next.error ?? "没有在拖入时套用排版预设") }
        try expect(next.quickResult && document.pageCount == 2 && next.options.range.isEmpty &&
                   next.options.layout == desk.options.layout && next.options.password.isEmpty,"自动套用，仅存不涉及页面内容的设置")
        try expect(abs(document.page(at:0)!.bounds(for:.mediaBox).width - 842) < 1,"预设 A3 纸")
        next.clearPreset(.layout)
        next.reset()
        next.receive([a],as:.layout)
        try await BatchTests.wait(next)
        try expect(next.result == nil && !next.home && next.options.layout == LayoutOptions(),"清除后恢复先预览")
        next.changeTool(.raster)
        next.options.format = .png; next.options.pixels = 1200
        next.savePreset()
        next.reset()
        next.load([a],as:.raster)
        try await BatchTests.wait(next)
        try expect(!next.home && next.result == nil && next.options.format == .png && next.options.pixels == 1200,"点击预览时也能应用，且不会直接导出")
        next.changeTool(.protect)
        next.savePreset()
        try expect(next.presets[.protect] == nil,"不记住密码")
        var options = ExportOptions()
        options.splitMode = .ranges
        options.parts = "1-3,4"
        try expect(DragPreset.capture(.split,options) == nil,"不能存文件专属页码")
        options.photo.width = -10
        try expect(DragPreset.capture(.resize,options) == nil,"不能存负画布尺寸")
        for t in Tool.allCases {
            guard let preset = DragPreset.capture(t,ExportOptions()) else { continue }
            let data = try JSONEncoder().encode(preset)
            let restored = try JSONDecoder().decode(DragPreset.self,from:data)
            try expect(restored == preset && restored.valid(for:t),"参数编解码 \(t)")
            if t.supportsClip {
                var safe = ExportOptions()
                safe.clipToPixels = true
                let saved = try JSONEncoder().encode(DragPreset.capture(t,safe))
                let option = try JSONDecoder().decode(DragPreset.self,from:saved)
                var defaults = ExportOptions()
                option.apply(to:&defaults)
                try expect(defaults.clipToPixels && option.valid(for:t),"不可丢掉只保留框内图像的选项 \(t)")
            }
        }
        print("OK  opt-in drag presets over relaunch, direct vs preview, invalid inputs, no text/path/credentials")
    }
}
