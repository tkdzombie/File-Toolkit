import Foundation

/// A notice refers to one proposed workbook, not a whole selection.
/// Positive counts require an explicit choice. A non-empty message without
/// a count means that even stored values cannot represent this split.
struct BookCheck:Equatable {
    var message=""
    var values=0
    var blocked:Bool { !message.isEmpty && values==0 }

    static func inspect(_ book:BookParts,indices:[Int]) throws -> BookCheck? {
        do {
            var names=BookNames(),result=BookCheck()
            let refs=try BookReferences(book,indices:indices,offset:0,reserve:&names)
            for i in indices {
                try Task.checkCancellation()
                let issue=try autoreleasepool {
                    // The sheet is parsed afresh and immediately discarded.
                    // Use the same formula and cached-value checks as export.
                    let tab=book.tabs[i]
                    let xml=try book.worksheet(i)
                    let cells=try BookAssembly.formulas(xml,refs:refs,index:i,title:tab.name,freeze:true)
                    for t in book.tables where t.sheet==i {
                        try t.xml.visit { node in
                            if ["calculatedColumnFormula","totalsRowFormula"].contains(node.name) {
                                _=try refs.formula(node.text,sheet:i)
                            }
                        }
                    }
                    for drawing in try book.input.links(tab.path) where drawing.role=="drawing" {
                        let p=try drawing.path(in:tab.path)
                        for chart in try book.input.links(p) where ["chart","chartEx"].contains(chart.role) {
                            let graph=try book.input.xml(chart.path(in:p))
                            try graph.visit { node in
                                if node.name.split(separator:":").last=="f" { _=try refs.formula(node.text,sheet:i) }
                            }
                        }
                    }
                    return cells
                }
                if result.message.isEmpty { result.message=issue.message }
                result.values+=issue.values
            }
            _=try refs.definedNames()
            return result.values==0 ? nil : result
        } catch is CancellationError { throw CancellationError() }
        catch { return BookCheck(message:error.localizedDescription) }
    }
}
