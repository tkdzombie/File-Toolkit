import Foundation

/// Keep short comparisons exact, including repeated headings. For very large
/// inputs use the longest ordered subset of unique matching lines as anchors.
/// No unbounded N-by-M table or recursion on one-character splits.
enum SequenceAlignment {
    static func pairs<T: Hashable>(_ a: [T], _ b: [T]) throws -> [(Int,Int)] {
        var output = [(Int,Int)]()
        func small(_ left: Range<Int>, _ right: Range<Int>) throws {
            let width = right.count+1
            var lengths = [Int32](repeating:0, count:(left.count+1)*width)
            for i in 0..<left.count {
                if i % 128 == 0 { try Task.checkCancellation() }
                var p = (i+1)*width+1
                for j in right {
                    if a[left.lowerBound+i] == b[j] { lengths[p] = lengths[p-width-1]+1 }
                    else { lengths[p] = max(lengths[p-1],lengths[p-width]) }
                    p += 1
                }
            }
            var i = left.count, j = right.count
            var reversed = [(Int,Int)]()
            while i > 0 && j > 0 {
                let p = i*width+j
                let x = left.lowerBound+i-1, y = right.lowerBound+j-1
                if a[x] == b[y] { reversed.append((x,y)); i -= 1; j -= 1 }
                else if lengths[p-1] < lengths[p-width] { i -= 1 }
                else { j -= 1 }
            }
            output.append(contentsOf:reversed.reversed())
        }
        func unique(_ items:[T], _ range: Range<Int>) throws -> [T:Int] {
            var indices = [T:Int]()
            for i in range {
                if i % 4096 == 0 { try Task.checkCancellation() }
                let key = items[i]
                indices[key] = indices[key] == nil ? i : -1
            }
            return indices
        }
        func anchors(_ left:Range<Int>,_ right:Range<Int>) throws -> [(Int,Int)] {
            let first = try unique(a,left), second = try unique(b,right)
            var ends = [Int](), chain = [(x:Int,y:Int,prev:Int)]()
            for x in left {
                if x % 4096 == 0 { try Task.checkCancellation() }
                guard first[a[x]] == x, let y = second[a[x]], y >= 0 else { continue }
                var l = 0, r = ends.count
                while l < r {
                    let mid = (l+r)/2
                    if chain[ends[mid]].y < y { l = mid+1 } else { r = mid }
                }
                chain.append((x,y,l > 0 ? ends[l-1] : -1))
                if l == ends.count { ends.append(chain.count-1) }
                else { ends[l] = chain.count-1 }
            }
            var result = [(Int,Int)]()
            var last = ends.last ?? -1
            while last >= 0 {
                let pair = chain[last]
                result.append((pair.x,pair.y))
                last = pair.prev
            }
            return result.reversed()
        }
        func visit(_ left: Range<Int>,_ right:Range<Int>, depth:Int) throws {
            try Task.checkCancellation()
            var x = left.lowerBound, y = right.lowerBound
            var u = left.upperBound, v = right.upperBound
            while x < u && y < v && a[x] == b[y] { output.append((x,y)); x += 1; y += 1 }
            while x < u && y < v && a[u-1] == b[v-1] { u -= 1; v -= 1 }
            if x < u && y < v {
                if u-x <= 1_200_000 / (v-y) { try small(x..<u,y..<v) }
                else if depth < 8 {
                    let found = try anchors(x..<u,y..<v)
                    if !found.isEmpty {
                        for (i,j) in found {
                            if x < i && y < j { try visit(x..<i,y..<j,depth:depth+1) }
                            output.append((i,j)); x = i+1; y = j+1
                        }
                        if x < u && y < v { try visit(x..<u,y..<v,depth:depth+1) }
                    }
                }
            }
            while u < left.upperBound { output.append((u,v)); u += 1; v += 1 }
        }
        try visit(a.indices,b.indices,depth:0)
        return output
    }
}
