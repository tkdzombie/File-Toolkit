import Foundation

extension PageSearch {
    // PDFKit locates the user's matches. PDFium independently supplies paint
    // operations. Never guess when geometry or occurrence counts disagree.
    private struct Candidate {
        let item:EditableContent.Item
        let text:String
        let occurrences:[NSRange]
        let box:CGRect

        func includes(_ rect:CGRect) -> Bool {
            let overlap = box.intersection(rect)
            guard !overlap.isEmpty else { return false }
            return overlap.width >= min(box.width,rect.width)*0.62 &&
                overlap.height >= min(box.height,rect.height)*0.62 &&
                box.insetBy(dx:-rect.width*0.3,dy:-rect.height*0.3).contains(CGPoint(x:rect.midX,y:rect.midY))
        }
    }

    private func matched(in layer:EditableContent,crop:CGRect,pageHits:[Hit],wanted:Set<UUID>) throws -> [(Candidate,[NSRange])] {
        let mismatch = DeskError("无法准确匹配原文。可改用“白底替换”并核对结果。")
        let needle = self.needle
        guard !needle.isEmpty, !wanted.isEmpty else { throw mismatch }
        var candidates = [Candidate]()
        for item in layer.items {
            guard let text = item.text, item.horizontal else { continue }
            let string = text as NSString
            var ranges = [NSRange]()
            var start = 0
            while start < string.length {
                let match = string.range(of:needle,options:flags,range:NSRange(location:start,length:string.length-start))
                guard match.location != NSNotFound, match.length > 0 else { break }
                guard Range(match,in:text) != nil else { throw mismatch }
                ranges.append(match)
                start = NSMaxRange(match)
            }
            if !ranges.isEmpty {
                let box = CGRect(x:crop.minX+item.box.minX*crop.width,y:crop.minY+item.box.minY*crop.height,
                                 width:item.box.width*crop.width,height:item.box.height*crop.height)
                candidates.append(Candidate(item:item,text:text,occurrences:ranges,box:box))
            }
        }
        var grouped = [Int:[Hit]]()
        for hit in pageHits where !hit.ocr {
            try Task.checkCancellation()
            let owners = candidates.indices.filter { candidates[$0].includes(hit.box) }
            if owners.count == 1, let owner = owners.first {
                grouped[owner,default:[]].append(hit)
            } else if wanted.contains(hit.id) { throw mismatch }
        }
        var changes = [(Candidate,[NSRange])]()
        for (key,found) in grouped where found.contains(where:{wanted.contains($0.id)}) {
            let match = candidates[key]
            guard found.count == match.occurrences.count else { throw mismatch }
            let parts = zip(found,match.occurrences).compactMap { hit,range in wanted.contains(hit.id) ? range:nil }
            changes.append((match,parts))
        }
        guard changes.reduce(0,{ $0 + $1.1.count }) == wanted.count else { throw mismatch }
        return changes
    }

    func substitutions(in layer:EditableContent, crop:CGRect, pageHits:[Hit], wanted:Set<UUID>) throws -> [Int:String] {
        let fresh = replacement.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !fresh.isEmpty, fresh.utf16.count <= 1024,
              !fresh.unicodeScalars.contains(where:CharacterSet.controlCharacters.contains) else {
            throw DeskError("请输入单行替换文字。")
        }
        var changes = [Int:String]()
        for (match,ranges) in try matched(in:layer,crop:crop,pageHits:pageHits,wanted:wanted) {
            let result = NSMutableString(string:match.text)
            for range in ranges.reversed() {
                if result.length - range.length + fresh.utf16.count > 1024 {
                    throw DeskError("替换后文字过长，请缩短替换内容。")
                }
                result.replaceCharacters(in:range,with:fresh)
            }
            changes[match.item.id] = result as String
        }
        return changes
    }

    static func draft(for span:TextSpan,on page:Sheet) throws -> TextDraft {
        let mismatch = DeskError("无法定位所选原文，请缩小选区或使用“编辑图文”。")
        if span.possibleParagraph {
            let layer = try EditableContent(page)
            let region = try layer.paragraph(span)
            return TextDraft(layer:layer,item:region.item,paragraph:region)
        }
        guard span.page == page.id, span.boxes.count == 1, let box = span.boxes.first, page.notes.isEmpty else { throw mismatch }
        var query = PageSearch()
        query.term = span.text
        query.exact = true
        let hits = try query.locate(in:[page],nativeOnly:true) { _ in }
        let targets = hits.filter {
            let overlap = $0.box.intersection(box), union = $0.box.union(box)
            return !overlap.isEmpty && overlap.width*overlap.height >= union.width*union.height*0.87
        }
        guard targets.count == 1, let target = targets.first else { throw mismatch }
        try Task.checkCancellation()
        let layer = try EditableContent(page)
        guard let matched = try? query.matched(in:layer,crop:page.crop,pageHits:hits,wanted:[target.id]),
              let (candidate,parts) = matched.first, let range = parts.first,
              (candidate.text as NSString).substring(with:range) == span.text else { throw mismatch }
        return TextDraft(layer:layer,item:candidate.item,part:.init(span:span,range:range))
    }

    func revised(_ pages:[Sheet],chosen:[Hit],in folder:URL,progress:(Int,Int) -> Void) throws -> [Sheet] {
        let targets = Dictionary(grouping:chosen,by:\.page)
        let all = Dictionary(grouping:hits,by:\.page)
        let input = try InputSnapshot(pages)
        var updated = pages
        var done = 0
        let fm = FileManager.default
        try fm.createDirectory(at:folder,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        for (index,page) in pages.enumerated() {
            guard let matches = targets[page.id], let visible = all[page.id] else { continue }
            try Task.checkCancellation()
            progress(done+1,targets.count)
            do {
                updated[index] = try autoreleasepool {
                    let layer = try EditableContent(page)
                    let changed = try substitutions(in:layer,crop:page.crop,pageHits:visible,wanted:Set(matches.map(\.id)))
                    let file = folder.appendingPathComponent("\(index).pdf")
                    try layer.write(replacements:changed,to:file)
                    return try page.materialized(at:file)
                }
            } catch is CancellationError { throw CancellationError() }
            catch { throw DeskError("第 \(index+1) 页未能替换，本次未改动任何页面。\n" + error.localizedDescription) }
            done += 1
        }
        guard done == targets.count else { throw DeskError("页面已改变，请重新查找。") }
        try input.validate()
        try Task.checkCancellation()
        return updated
    }
}

extension Desk {
    func replaceMatches(_ items:[PageSearch.Hit],focused:PageSearch.Hit) {
        guard busy == nil, tool == .find, let index = pages.firstIndex(where:{$0.id == focused.page}) else { return }
        window?.makeFirstResponder(nil)
        let request = find, currentPages = pages
        let root = temp.appendingPathComponent(UUID().uuidString,isDirectory:true)
        busy = "正在替换原文…"
        Task { [self] in
            var adopted = false
            defer {
                if !adopted { try? FileManager.default.removeItem(at:root) }
                busy = nil
            }
            do {
                let update: @Sendable (Int,Int) -> Void = { [weak self] i,total in
                    Task { @MainActor [weak self] in
                        if self?.canCancel == true, self?.find.current?.id == focused.id {
                            self?.busy = "正在替换原文  \(i) / \(total)"
                        }
                    }
                }
                let revised = try await background { try request.revised(currentPages,chosen:items,in:root,progress:update) }
                guard tool == .find, find.current?.id == focused.id, pages.map(\.id) == currentPages.map(\.id) else { return }
                checkpoint()
                pages = revised
                selected = revised[index].id
                activeNote = nil
                adopted = true
                toast("已替换 \(items.count) 处 · ⌘Z 撤销")
            } catch is CancellationError { toast("已停止") }
            catch { self.error = error.localizedDescription }
        }
    }
}
