import SwiftUI

/// SwiftUI's formatted integer field can keep an old model value while the
/// editor displays invalid text. Invalidate on every edit, including ⌘V and ⌘S.
/// The tools take bounded, nonnegative values. A negative value is never a job.
struct IntegerDraft {
    private var raw:String?
    private var parsed:Int?
    func display(_ value:Int) -> String {
        if value==parsed,let raw { return raw }
        return value<0 ? "" : String(value)
    }
    mutating func change(_ input:String,allowZero:Bool=false) -> Int {
        raw=input
        let n=Self.parse(input)
        let accepted=(n==0 && !allowZero) ? -1 : n
        parsed=accepted
        return accepted
    }
    private static func parse(_ input:String) -> Int {
        guard input.utf8.prefix(129).count<=128 else { return -1 }
        let digits=input.trimmingCharacters(in:.whitespacesAndNewlines).unicodeScalars
        guard !digits.isEmpty,digits.count<=9 else { return -1 }
        var sum=0
        for scalar in digits {
            let code=Int(scalar.value)
            switch code {
            case 48...57: sum=sum*10+code-48
            case 0xFF10...0xFF19: sum=sum*10+code-0xFF10
            default: return -1
            }
        }
        return sum
    }
    mutating func sync(_ value:Int) {
        if parsed != value { raw=nil;parsed=nil }
    }
}

struct IntegerField:View {
    private let title:String
    @Binding private var value:Int
    private let allowZero:Bool
    @LocalState private var draft=IntegerDraft()
    init(_ title:String,value:Binding<Int>,allowZero:Bool=false) {
        self.title=title
        _value=value
        self.allowZero=allowZero
    }
    var body:some View {
        TextField(title,text:Binding(get:{ draft.display(value) },set:{
            value=draft.change($0,allowZero:allowZero)
        }))
        .onChange(of:value) { _,newValue in draft.sync(newValue) }
    }
}
