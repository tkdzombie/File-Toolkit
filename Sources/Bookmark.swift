import Foundation

/// One link follows its target Sheet during page edits. Parent references use
/// stable IDs, never page indices. One page may contain any number of links.
struct Bookmark:Hashable,Identifiable {
    struct Destination:Hashable {
        enum Mode:String,CaseIterable {
            case fit="Fit",bounds="FitB",horizontal="FitH",vertical="FitV"
            case boundsH="FitBH",boundsV="FitBV",point="XYZ",rect="FitR"
            var arity:Int {
                switch self {
                case .fit,.bounds:return 0
                case .horizontal,.vertical,.boundsH,.boundsV:return 1
                case .point:return 3
                case .rect:return 4
                }
            }
        }
        var mode:Mode = .fit
        var values=[Double?]()
        var valid:Bool {
            guard values.count==mode.arity,values.allSatisfy({ abs($0 ?? 0)<=1e9 }) else { return false }
            if mode == .point,(values[2] ?? 0)<0 { return false }
            if mode == .rect {
                let v=values.compactMap { $0 }
                return v.count==4 && v[0]<v[2] && v[1]<v[3]
            }
            return true
        }
    }
    static let maxDepth=32
    static let maxCount=100_000
    var id=UUID()
    var parent:UUID?
    var title:String
    var order:Int
    var ordered=false
    var expanded=true
    var flags=0
    var rgb=[Double]()
    // A targetless branch travels with its first descendant.
    var destination:Destination? = .init()
    // Privacy mode must check each title, including siblings on an edited page.
    var typed=false

    static func copied(_ marks:[Self]) -> [Self] {
        let ids=Dictionary(uniqueKeysWithValues:marks.map { ($0.id,UUID()) })
        return marks.map { item in
            var copy=item
            copy.id=ids[item.id]!
            if let parent=copy.parent { copy.parent=ids[parent] ?? parent }
            return copy
        }
    }
}
