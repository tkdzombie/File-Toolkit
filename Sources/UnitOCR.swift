import AppKit
import Vision

/// A lone character in a scan may be too small or too far from its number
/// to be recognized. Re-read tightly spaced pairs of the actual image crops.
/// Never render a guessed value, synthesize a prefix or copy from another row.
enum UnitOCR {
    private struct Pair {
        let number:String
        let quantity:CGRect
        let unit:CGRect
        let row:Int
        let column:Int
    }
    private static func units(_ value:String) -> Bool {
        let s = value.filter { !$0.isWhitespace }.lowercased()
        return s.hasSuffix("单位") || s.hasSuffix("單位") || ["unit","units","uom","u/m"].contains(s)
    }
    private static func numeric(_ value:String) -> Bool {
        (1...9).contains(value.count) && value.contains(where:\.isNumber) &&
        value.allSatisfy { $0.isASCII && ($0.isNumber || ",.-+".contains($0)) }
    }

    static func read(_ source:[[String]],in cells:[TableText.Cell],image:CGImage) throws -> [[String]] {
        guard !cells.isEmpty, image.width <= 4096, image.height <= 4096, let columns = source.first?.count,
              columns > 1 else { return source }
        var unitColumns = Set<Int>()
        for row in source.prefix(3) {
            for i in row.indices where i > 0 && units(row[i]) { unitColumns.insert(i) }
        }
        guard !unitColumns.isEmpty else { return source }
        let pending = cells.filter {
            unitColumns.contains($0.column) && source[$0.row][$0.column].isEmpty &&
            numeric(source[$0.row][$0.column-1])
        }
        guard !pending.isEmpty else { return source }
        try Task.checkCancellation()
        let white = CGColor(gray:1,alpha:1)
        let gray = CGColorSpaceCreateDeviceGray()
        let w = image.width,h = image.height
        guard let c = CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:0,
                                space:gray,bitmapInfo:CGImageAlphaInfo.none.rawValue),
              let pixels = c.data?.assumingMemoryBound(to:UInt8.self) else { return source }
        c.setFillColor(white)
        c.fill(CGRect(x:0,y:0,width:w,height:h))
        c.draw(image,in:CGRect(x:0,y:0,width:w,height:h))
        let scale = CGAffineTransform(scaleX:CGFloat(w),y:CGFloat(h))
        func ink(_ box:CGRect) -> CGRect? {
            let rect = box.intersection(Sheet.full).applying(scale)
            guard !rect.isEmpty, rect.minX.isFinite, rect.minY.isFinite, rect.width >= 10, rect.height >= 12 else { return nil }
            let inside = rect.insetBy(dx:rect.width*0.027,dy:rect.height*0.11)
            var left = w,right = 0,top = h,bottom = 0,n = 0
            for y in max(0,Int(inside.minY))..<min(h,Int(inside.maxY)) {
                let line = pixels.advanced(by:y*c.bytesPerRow)
                for x in max(0,Int(inside.minX))..<min(w,Int(inside.maxX)) where line[x] < 146 {
                    left = min(x,left); right = max(x+1,right)
                    top = min(y,top); bottom = max(y+1,bottom)
                    n += 1
                }
            }
            guard right-left >= 3, bottom-top >= 8, n >= 12 else { return nil }
            let density = Double(n)/Double((right-left)*(bottom-top))
            guard (0.055...0.72).contains(density) else { return nil }
            return CGRect(x:left,y:top,width:right-left,height:bottom-top)
        }
        var locations = [Int:CGRect]()
        for cell in cells { locations[cell.row*columns+cell.column] = cell.box }
        var pairs = [Pair]()
        for cell in pending {
            try Task.checkCancellation()
            guard let previous = locations[cell.row*columns+cell.column-1], let unit = ink(cell.box),
                  let number = ink(previous), unit.minX > number.maxX,
                  (0.55...1.32).contains(unit.width/unit.height),
                  (0.5...1.45).contains(number.height/unit.height),
                  abs(unit.midY-number.midY) < unit.height*0.32,
                  number.width < unit.height*5.6 else { continue }
            pairs.append(Pair(number:source[cell.row][cell.column-1],quantity:number,unit:unit,row:cell.row,column:cell.column))
            if pairs.count >= 128 { break }
        }
        guard !pairs.isEmpty, let grayImage = c.makeImage() else { return source }
        var result = source
        for offset in stride(from:0,to:pairs.count,by:10) {
            let chunk = Array(pairs.dropFirst(offset).prefix(10))
            var votes = [[String:Int]](repeating:[:],count:chunk.count)
            for (height,gap) in [(84,0.09),(64,0.12),(44,0.08),(96,0.15)] {
                try Task.checkCancellation()
                let pass = try recognize(chunk,image:grayImage,height:height,gap:gap)
                for (i,label) in pass { votes[i][label,default:0] += 1 }
                if votes.allSatisfy({ $0.count > 1 || ($0.values.first ?? 0) >= 2 }) { break }
            }
            for (i,pair) in chunk.enumerated() {
                if votes[i].count == 1, let match = votes[i].first, match.value >= 2 {
                    result[pair.row][pair.column] = match.key
                }
            }
        }
        return result
    }

    private static func recognize(_ pairs:[Pair],image:CGImage,height:Int,gap:CGFloat) throws -> [Int:String] {
        let size = CGFloat(height), h = height*2*pairs.count
        let longest = pairs.map { ($0.quantity.width+$0.unit.width)/$0.quantity.union($0.unit).height }.max() ?? 0
        let w = height * max(6,Int(ceil(longest))+2)
        guard let strip = CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:0,
                                    space:CGColorSpaceCreateDeviceGray(),bitmapInfo:CGImageAlphaInfo.none.rawValue) else { return [:] }
        strip.setFillColor(CGColor(gray:1,alpha:1))
        strip.fill(CGRect(x:0,y:0,width:w,height:h))
        strip.interpolationQuality = .high
        for (i,pair) in pairs.enumerated() {
            let combined = pair.quantity.union(pair.unit)
            let scale = size/combined.height
            var left = size
            for box in [pair.quantity,pair.unit] {
                guard let fragment = image.cropping(to:box) else { return [:] }
                let base = CGFloat(pairs.count-1-i)*size*2+0.5*size
                let frame = CGRect(x:left,y:base+(combined.maxY-box.maxY)*scale,
                                   width:box.width*scale,height:box.height*scale)
                strip.draw(fragment,in:frame)
                left = frame.maxX+gap*size
            }
        }
        guard let sample = strip.makeImage() else { return [:] }
        let request = VNRecognizeTextRequest()
        request.recognitionLanguages = ["zh-Hans","en-US","zh-Hant"]
        request.usesLanguageCorrection = false
        try VNImageRequestHandler(cgImage:sample).perform([request])
        var values = [Int:String]()
        for item in request.results ?? [] {
            let i = Int((1-item.boundingBox.midY)*CGFloat(pairs.count))
            guard pairs.indices.contains(i), let pick = item.topCandidates(1).first, pick.confidence >= 0.5 else { continue }
            let s = ChineseText.readable(pick.string).filter { !$0.isWhitespace }
            let expected = pairs[i].number
            guard s.hasPrefix(expected), s.count == expected.count+1, let last = s.last, last.isLetter,
                  last.unicodeScalars.count == 1, item.boundingBox.width*CGFloat(w) > size else { continue }
            values[i] = String(last)
        }
        return values
    }
}
