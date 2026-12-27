import Foundation

struct CompareOptions: Equatable {
    var reverse = false
    var ignoreSpace = false
    var changesOnly = false
    var tolerance = 24
}

struct DocumentPair {
    let left: [Sheet]
    let right: [Sheet]
    let leftName: String
    let rightName: String
    var count: Int { max(left.count,right.count) }
}

extension ExportJob {
    var comparisonSides: DocumentPair? {
        guard let first = pages.first else { return nil }
        var a = pages.filter { $0.fileGroup == first.fileGroup }
        var b = pages.filter { $0.fileGroup != first.fileGroup }
        if b.isEmpty && a.count == 2 { b = [a.removeLast()] }
        guard let second = b.first, b.allSatisfy({ $0.fileGroup == second.fileGroup }) else { return nil }
        if options.compare.reverse { swap(&a,&b) }
        func name(_ side:[Sheet]) -> String {
            let suffix = side.count == 1 ? " · 第 \(side[0].index+1) 页" : ""
            return original(side[0]).lastPathComponent + suffix
        }
        return DocumentPair(left:a,right:b,leftName:name(a),rightName:name(b))
    }

    func comparison() throws -> TextComparison {
        guard let pair = comparisonSides else { throw DeskError("请导入两份文件，或选择两页。") }
        let input = try InputSnapshot(pages)
        func read(_ side:[Sheet]) throws -> [TextComparison.Line] {
            var result = [TextComparison.Line]()
            let documents = PDFEngine.Documents()
            for page in side {
                try Task.checkCancellation()
                let rows = try TextEngine.rows(page,forceOCR:options.forceOCR,files:documents)
                for row in rows {
                    let text = row.joined(separator:"\t")
                    if !text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {
                        result.append(.init(page:page.index+1,value:text))
                    }
                }
            }
            return result
        }
        let a = try read(pair.left), b = try read(pair.right)
        guard !a.isEmpty || !b.isEmpty else { throw DeskError("没有找到可比较的文字，请使用页面比对。") }
        let report = try TextComparison(left:pair.leftName,right:pair.rightName,a:a,b:b,ignoreSpace:options.compare.ignoreSpace)
        try input.validate()
        return report
    }
}

struct TextComparison: Identifiable {
    struct Line {
        let page: Int
        let value: String
    }
    struct Part {
        var text: String
        let marked: Bool
    }
    struct Cell {
        let page: Int
        let pieces: [Part]
        var text: String { pieces.map(\.text).joined() }
    }
    enum Kind: String, CaseIterable {
        case unchanged = "相同", removed = "删除", added = "新增", edited = "修改"
    }
    struct Row: Identifiable {
        let id: Int
        let kind: Kind
        let left: Cell?
        let right: Cell?
        var changed: Bool { kind != .unchanged }
    }
    let id = UUID()
    let left: String
    let right: String
    let rows: [Row]
    let changes: Int
    let ignoreSpace: Bool
    init(left:String, right:String, a:[Line], b:[Line], ignoreSpace:Bool) throws {
        self.left = left
        self.right = right
        self.ignoreSpace = ignoreSpace
        func normalized(_ item: Line) -> String {
            ignoreSpace ? item.value.filter { !$0.isWhitespace } : item.value
        }
        let keysA = a.map(normalized), keysB = b.map(normalized)
        var result = [Row]()
        var count = 0
        func cell(_ item:Line?, same:Set<Int>?, all:Bool) -> Cell? {
            guard let item else { return nil }
            guard let same else { return Cell(page:item.page,pieces:[Part(text:item.value,marked:all)]) }
            var segments = [Part]()
            var p = 0
            var current = ""
            var flag = false
            for c in item.value {
                let skip = ignoreSpace && c.isWhitespace
                let changed = !skip && !same.contains(p)
                if flag != changed && !current.isEmpty {
                    segments.append(Part(text:current,marked:flag))
                    current = ""
                }
                flag = changed
                current.append(c)
                if !skip { p += 1 }
            }
            if !current.isEmpty { segments.append(Part(text:current,marked:flag)) }
            return Cell(page:item.page,pieces:segments)
        }
        func row(_ i:Int?,_ j:Int?,_ kind:Kind) throws {
            var prev:Set<Int>?, next:Set<Int>?
            if let i, let j, kind == .edited {
                let matches = try SequenceAlignment.pairs(Array(keysA[i]),Array(keysB[j]))
                prev = Set(matches.map { $0.0 }); next = Set(matches.map { $0.1 })
            }
            let lhs = cell(i.map { a[$0] },same:prev,all:kind == .removed)
            let rhs = cell(j.map { b[$0] },same:next,all:kind == .added)
            if kind != .unchanged { count += 1 }
            result.append(Row(id:result.count,kind:kind,left:lhs,right:rhs))
        }
        var i = 0, j = 0
        let aligned = try SequenceAlignment.pairs(keysA,keysB)
        for (x,y) in aligned + [(a.count,b.count)] {
            try Task.checkCancellation()
            while i < x && j < y { try row(i,j,.edited); i += 1; j += 1 }
            while i < x { try row(i,nil,.removed); i += 1 }
            while j < y { try row(nil,j,.added); j += 1 }
            if x < a.count { try row(x,y,.unchanged); i = x+1; j = y+1 }
        }
        rows = result
        changes = count
    }

    func html(onlyChanges:Bool) -> String {
        let escape = TextFormats.escapedHTML
        let title = changes == 0 ? "未发现文字差异" : "共 \(changes) 行差异"
        var doc = """
        <!doctype html><html lang="zh-CN"><head><meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none';style-src 'unsafe-inline';base-uri 'none'">
        <meta name="viewport" content="width=device-width,initial-scale=1">
        <title>文字比对报告</title><style>
        body{margin:auto;max-width:85rem;color:#20283b;padding:3vw;font:15px/1.6 system-ui,sans-serif}
        h1{font-size:24px;font-weight:650;margin:.25em 0}p,small{color:#58627b}
        table{width:100%;border-collapse:collapse;table-layout:fixed}th,td{text-align:left;padding:10px 14px;overflow-wrap:anywhere;border:1px solid #d9deea}
        th{background:#edf0f9;position:sticky;top:0}td{vertical-align:top;white-space:pre-wrap;tab-size:4}
        small{display:block;margin-bottom:4px}.diff td:first-child{background:#fff5f3}.diff td+td{background:#eefaf5}
        ins,del{font-weight:650;padding:0 1px}del{color:#a81f25;background:#ffdddc}ins{color:#065945;background:#bef2dd}
        @media print{body{padding:0;font-size:11pt}th{position:static}tr{break-inside:avoid}}
        </style></head><body><h1>文字比对 · \(title)</h1>
        <p>\(ignoreSpace ? "忽略空格 · " : "")\(onlyChanges ? "仅显示差异 · " : "")按文字行对齐，图形和版式未比较。扫描件请核对识别结果。</p>
        <table><thead><tr><th>原版　\(escape(left))</th><th>新版　\(escape(right))</th></tr></thead><tbody>
        """
        func cell(_ value:Cell?,_ tag:String,_ kind:Kind) -> String {
            guard let value else { return "<td></td>" }
            var content = "<td><small>第 \(value.page) 页 · \(kind.rawValue)</small>"
            for part in value.pieces {
                let safe = escape(part.text)
                content += part.marked ? "<\(tag)>" + safe + "</\(tag)>" : safe
            }
            return content + "</td>"
        }
        for row in rows where !onlyChanges || row.changed {
            doc += row.changed ? "<tr class=\"diff\">" : "<tr>"
            doc += cell(row.left,"del",row.kind) + cell(row.right,"ins",row.kind) + "</tr>\n"
        }
        return doc + "</tbody></table></body></html>"
    }
}

extension Desk {
    func previewComparison() {
        guard busy == nil, tool == .compare else { return }
        busy = "正在逐行比对…"
        Task {
            defer { busy = nil }
            do {
                let task = try job()
                let result = try await background { try task.comparison() }
                review = result
            } catch is CancellationError { toast("已停止") }
            catch { self.error = error.localizedDescription }
        }
    }
}
