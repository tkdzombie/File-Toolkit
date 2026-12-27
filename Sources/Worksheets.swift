import Foundation

struct WorksheetOptions:Equatable,Codable {
    var tablesOnly = false
    var combine = false
    var skipRepeatedHeader = false

    func header(_ tables:[[[String]]]) -> [String]? {
        guard combine,skipRepeatedHeader,tables.count > 1,
              let line = tables.first?.first,
              line.filter({ !$0.trimmingCharacters(in:.whitespaces).isEmpty }).count >= 2 else { return nil }
        return line
    }
    func join(_ tables:[[[String]]]) -> [[[String]]] {
        guard combine,tables.count > 1 else { return tables }
        let first = header(tables)
        var rows = [[String]]()
        for (i,table) in tables.enumerated() {
            if i > 0, let first, table.first == first { rows.append(contentsOf:table.dropFirst()) }
            else { rows.append(contentsOf:table) }
        }
        return [rows]
    }
}
