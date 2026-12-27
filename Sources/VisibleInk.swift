import Foundation

/// Binary comparison of a page rendered with and without its text layer.
struct VisibleInk {
    private let data:Data
    private let width:Int
    private let height:Int
    private let offset:Int
    init(_ sheet:Sheet) throws {
        let scratch=try Scratch()
        defer { scratch.clean() }
        let path=scratch.url("ink")
        try LocalPDF.run(["ink",sheet.source.path,String(sheet.index),String((sheet.turns%4+4)%4)],
                         output:path,helper:.editor,strict:true)
        let bytes=try Data(contentsOf:path)
        guard let end=bytes.firstIndex(of:10), end<32,
              let header=String(data:bytes.prefix(end),encoding:.ascii) else { throw DeskError("缺少页面校对图。") }
        let size=header.split(separator:" ").compactMap { Int($0) }
        guard size.count==2, size.allSatisfy({ (1...2304).contains($0) }),
              bytes.count==end+1+size[0]*size[1] else { throw DeskError("页面校对图不完整。") }
        width=size[0]
        height=size[1]
        offset=end+1
        data=bytes
    }
    func contains(_ box:CGRect) -> Bool {
        let rect=box.intersection(Sheet.full)
        guard !rect.isEmpty, rect.width.isFinite,rect.height.isFinite else { return false }
        let inner=rect.insetBy(dx:rect.width*0.04,dy:rect.height*0.03)
        let x1=Int(floor(inner.minX*CGFloat(width))), x2=min(width,Int(ceil(inner.maxX*CGFloat(width))))
        let y1=Int(floor(inner.minY*CGFloat(height))), y2=min(height,Int(ceil(inner.maxY*CGFloat(height))))
        guard x2>x1,y2>y1 else { return false }
        return data.withUnsafeBytes { (buf:UnsafeRawBufferPointer) in
            var found=0
            for y in y1..<y2 {
                let start=offset+y*width
                for x in x1..<x2 where buf[start+x] != 0 {
                    found+=1
                    if found>=3 { return true }
                }
            }
            return false
        }
    }
}
