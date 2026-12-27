import Foundation

/// A report consists of typed values. No cell formula, link or name is
/// copied to its result. Keep numerics and their display formats separate.
struct RowValue:Hashable {
    enum Kind { case blank,text,number,boolean,error,missing }
    let kind:Kind
    let raw:String
    var format=RowFormat()
    var cached=false

    static let blank=RowValue(kind:.blank,raw:"")
    static func text(_ value:String) -> Self { value.isEmpty ? .blank:.init(kind:.text,raw:value) }
    var empty:Bool { kind == .blank || kind == .text && raw.isEmpty }
    var display:String {
        switch kind {
        case .blank: return ""
        case .missing: return "待重算"
        case .number: return format.show(raw)
        case .boolean: return raw=="1" ? "TRUE":"FALSE"
        default: return raw
        }
    }

    /// ST_Xstring uses a single escape pass, including when representing
    /// a literal sequence such as _x000D_ with an escaped underscore.
    static func decoded(_ s:String) throws -> String {
        guard s.utf16.count<=32767*7 else { throw DeskError("单个单元格文本过长。") }
        guard s.contains("_x") else { return try checked(s) }
        let src=Array(s.utf16)
        var dest=[UInt16](),i=0
        dest.reserveCapacity(src.count)
        while i<src.count {
            if i+6<src.count,src[i]==95,src[i+1]==120,src[i+6]==95,
               let hex=UInt16(String(decoding:src[i+2..<i+6],as:UTF16.self),radix:16) {
                dest.append(hex)
                i+=7
            } else { dest.append(src[i]); i+=1 }
        }
        let str=String(decoding:dest,as:UTF16.self)
        guard str.utf16.elementsEqual(dest) else { throw DeskError("工作表有无效的文本编码。") }
        return try checked(str)
    }
    static func checked(_ s:String) throws -> String {
        guard s.utf16.count<=32767,!s.unicodeScalars.contains(where:{
            $0.value==65534 || $0.value==65535 || $0.value<32 && ![9,10,13].contains($0.value)
        }) else { throw DeskError("单元格包含不支持的字符或超过 Excel 文字上限。") }
        return s
    }
}

struct RowFormat:Hashable {
    let id:Int
    let custom:String?
    private enum Display:Hashable { case basic,pad(Int),amount(Int,Bool,String),percent(Int),date,stamp,time(Bool),elapsed }
    private let display:Display
    var calendarDate:Bool { display == .date || display == .stamp }
    var padded:Bool { if case .pad=display { return true }; return false }

    init(id:Int=0,code:String?=nil) {
        self.id=code==nil ? id:0
        self.custom=code
        display=Self.classify(id,code)
    }

    private static func classify(_ id:Int,_ code:String?) -> Display {
        if let code {
            var pattern="",quoted=false,skip=false,bracket=false,annotation=""
            for c in code.lowercased() {
                if skip { skip=false; continue }
                if c=="\"" { quoted.toggle(); continue }
                if quoted { continue }
                if c=="\\" || c=="_" || c=="*" { skip=true; continue }
                if c=="[" { bracket=true;annotation="";continue }
                if c=="]" {
                    if ["h","hh","m","mm","s","ss"].contains(annotation) { return .elapsed }
                    bracket=false
                    continue
                }
                if bracket { annotation.append(c); continue }
                if c==";" { break }
                pattern.append(c)
            }
            let clock=pattern.contains("h") || pattern.contains("s")
            if pattern.contains("y") || pattern.contains("d") || (!clock && pattern.contains("m")) {
                return clock ? .stamp:.date
            }
            if clock { return .time(pattern.contains("s")) }
            if pattern.utf8.count>1,pattern.utf8.count<=64,pattern.allSatisfy({ $0=="0" }) {
                return .pad(pattern.utf8.count)
            }
            let digits=pattern.split(separator:".").dropFirst().first?.prefix(while:{ $0=="0" }).count ?? 0
            if pattern.contains("%") { return .percent(min(digits,12)) }
            if pattern.contains("0"),digits<=15,!pattern.contains("e"),!pattern.contains("#0#") {
                let first=code.prefix { $0 != ";" }
                let currency=first.first { "¥￥€£₹₩₽".contains($0) }
                let symbol=currency.map(String.init) ?? (first.contains("$") && !first.contains("[$-") ? "$":"")
                let grouped=pattern.contains("#,##0")
                if digits>0 || grouped || !symbol.isEmpty { return .amount(digits,grouped,symbol) }
            }
            return .basic
        }
        switch id {
        case 2: return .amount(2,false,"")
        case 3,5,6,37,38,41,42: return .amount(0,true,"")
        case 4,7,8,39,40,43,44: return .amount(2,true,"")
        case 9,10: return .percent(id==9 ? 0:2)
        case 14...17,27...31,34...36,50...58: return .date
        case 18,20,32: return .time(false)
        case 19,21,33,45,47: return .time(true)
        case 22: return .stamp
        case 46: return .elapsed
        default: return .basic
        }
    }

    func numeric(_ raw:String,from1904:Bool,cached:Bool) throws -> RowValue {
        guard !raw.isEmpty,raw.utf8.count<=80,let n=Double(raw),n.isFinite,
              raw.utf8.allSatisfy({ (48...57).contains($0) || [43,45,46,69,101].contains($0) }) else {
            throw DeskError("表格数字不是有效的数值。")
        }
        var text=raw
        if from1904,calendarDate {
            guard (-1462..<2_958_466).contains(n) else { throw DeskError("日期超出可转换范围。") }
            let days=n+1462
            text=days.rounded()==days ? String(Int(days)):String(days)
        }
        return RowValue(kind:.number,raw:text,format:self,cached:cached)
    }

    private static let calendar:Calendar = {
        var cal=Calendar(identifier:.gregorian)
        cal.timeZone=TimeZone(secondsFromGMT:0)!
        return cal
    }()

    /// ISO cells describe a date or wall clock independent of the workbook's
    /// date base. Normalize once to a standard Excel serial for mixed inputs.
    static func iso(_ value:String,cached:Bool) throws -> RowValue {
        let invalid=DeskError("日期格式无效，请使用如 2026-06-30 或 13:20:00 的日期和时间。")
        guard (5...24).contains(value.utf8.count) else { throw invalid }
        let s=Array(value.utf8)
        var i=0
        func number(_ count:Int) throws -> Int {
            guard count>0,i+count<=s.count else { throw invalid }
            var n=0
            for _ in 0..<count {
                guard (48...57).contains(s[i]) else { throw invalid }
                n=n*10+Int(s[i])-48
                i+=1
            }
            return n
        }
        func take(_ c:UInt8)->Bool {
            if i<s.count,s[i]==c { i+=1;return true }
            return false
        }
        var serial=0.0
        let date=s[4]==45
        if date {
            let year=try number(4)
            guard year>=1900,take(45) else { throw invalid }
            let month=try number(2)
            guard take(45) else { throw invalid }
            let day=try number(2)
            let parts=DateComponents(year:year,month:month,day:day)
            guard parts.isValidDate(in:calendar),let instant=calendar.date(from:parts) else { throw invalid }
            serial=(instant.timeIntervalSince1970/86400).rounded()+25569
            if serial<=60 { serial-=1 }
            if i==s.count { return try RowFormat(id:14).numeric(String(Int(serial)),from1904:false,cached:cached) }
            guard take(84) else { throw invalid }
        } else { _=take(84) }
        let hour=try number(2)
        guard hour<24,take(58) else { throw invalid }
        let minute=try number(2)
        guard minute<60 else { throw invalid }
        var second=0,ms=0
        if take(58) {
            second=try number(2)
            guard second<60 else { throw invalid }
            if take(46) {
                let n=s.count-i-(s.last==90 ? 1:0)
                guard (1...3).contains(n) else { throw invalid }
                ms=try number(n)*[0,100,10,1][n]
            }
        }
        _=take(90)
        guard i==s.count else { throw invalid }
        serial+=Double((hour*3600+minute*60+second)*1000+ms)/86_400_000
        let code=(date ? "yyyy-mm-dd ":"")+"hh:mm:ss"+(ms==0 ? "":".000")
        return try RowFormat(code:code).numeric(String(serial),from1904:false,cached:cached)
    }

    func show(_ raw:String) -> String {
        guard let d=Double(raw),d.isFinite else { return raw }
        switch display {
        case let .pad(count):
            guard d.rounded()==d,abs(d)<1e16 else { return raw }
            let part=String(Int(abs(d)))
            return (d<0 ? "-":"")+String(repeating:"0",count:max(0,count-part.count))+part
        case let .amount(digits,grouped,symbol):
            guard abs(d)<1e15 else { return raw }
            var text=String(format:"%.*f",digits,abs(d))
            if grouped {
                var index=(text.firstIndex(of:".") ?? text.endIndex)
                while text.distance(from:text.startIndex,to:index)>3 {
                    let offset=text.distance(from:text.startIndex,to:index)-3
                    text.insert(",",at:text.index(text.startIndex,offsetBy:offset))
                    index=text.index(text.startIndex,offsetBy:offset)
                }
            }
            return (d<0 ? "-":"")+symbol+text
        case let .percent(digits): return abs(d)<1e16 ? String(format:"%.*f%%",digits,d*100):raw
        case .date,.stamp,.time,.elapsed:
            guard (0..<2_958_466).contains(d) else { return raw }
            let ms=Int((d*86_400_000).rounded())
            let second=ms/1000
            let days=display == .date ? Int(floor(d)):second/86400
            let hour=display == .elapsed ? second/3600 : second/3600%24
            let time=String(format:"%02d:%02d",hour,second/60%60)
            let full=time+String(format:":%02d",second%60)+(ms%1000==0 ? "":String(format:".%03d",ms%1000))
            if case let .time(seconds)=display { return seconds ? full:time }
            if display == .elapsed { return full }
            let date:String
            if days==60 { date="1900-02-29" }
            else {
                let offset=days-25569+(days<60 ? 1:0)
                let dateUTC=Date(timeIntervalSince1970:Double(offset)*86400)
                let parts=Self.calendar.dateComponents([.year,.month,.day],from:dateUTC)
                date=String(format:"%04d-%02d-%02d",parts.year ?? 0,parts.month ?? 0,parts.day ?? 0)
            }
            return display == .date ? date:date+" "+(ms%60_000==0 ? time:full)
        case .basic:
            if abs(d)<1e15,d.rounded()==d { return String(Int(d)) }
            return raw
        }
    }
}
