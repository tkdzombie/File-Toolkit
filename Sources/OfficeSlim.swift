import AppKit
import ImageIO
import UniformTypeIdentifiers

struct OfficeSlimOptions:Equatable,Codable {
    enum Quality:String,CaseIterable,Codable {
        case print="高清",standard="标准",mail="小文件"
        var edge:Int { self == .print ? 2880 : self == .standard ? 1800 : 1200 }
        var quality:Double { self == .print ? 0.89 : self == .standard ? 0.77 : 0.64 }
    }
    var quality=Quality.standard
    var limitKB:Int?
    var valid:Bool { limitKB.map { (1...1_000_000).contains($0) } ?? true }
}

enum OfficeSlim {
    struct Summary {
        let before:Int64
        let after:Int64
        let images:Int
        let changed:Int
    }
    private struct Level {
        let edge:Int
        let quality:Double
        init(_ value:OfficeSlimOptions.Quality) { edge=value.edge; quality=value.quality }
        init(_ edge:Int,_ quality:Double) { self.edge=edge; self.quality=quality }
    }
    private static let automatic:[Level]=[Level(.print),Level(2280,0.82),Level(.standard),Level(1500,0.7),
                                          Level(.mail),Level(960,0.55),Level(720,0.48),Level(560,0.42)]

    @discardableResult static func write(_ source:URL,to output:URL,options:OfficeSlimOptions,
                                         update:(Int,Int)->Void={ _,_ in }) throws -> Summary {
        guard options.valid else { throw DeskError("请填写 1 到 1000000 KB 的上限。") }
        guard try FileStamp(output)==nil,let stamp=try FileStamp(source),stamp.regular else {
            throw DeskError("目标文件已存在或原件无法读取。")
        }
        let doc=try OfficeParts(source)
        let before=Int64(stamp.size)
        let budget=Int64(options.limitKB ?? 0)*1000
        let names=Set(doc.images)
        let scratch=try Scratch()
        defer { scratch.clean() }
        let fits=budget>0 && before<=budget
        let levels=budget>0 && !fits ? automatic : [Level(options.quality)]
        let minimum=before-doc.images.reduce(0) { $0 + Int64(doc.package.storedBytes($1) ?? 0) }
        let limitError=DeskError("“\(source.lastPathComponent)”无法压到 \(budget/1000) KB，请提高上限。")
        if budget>0 && minimum>budget { throw limitError }
        for (step,level) in levels.enumerated() {
            try Task.checkCancellation()
            let temp=scratch.url("optimized."+source.pathExtension)
            var index=0
            let count=try doc.package.rewrite(to:temp) { name,data in
                guard names.contains(name),!fits else { return nil }
                index+=1
                update(index+step*names.count,levels.count*names.count)
                return try replacement(data,for:name,level:level)
            }
            let size=ExportJob.bytes(temp)
            guard size>0,size<=before else { throw DeskError("无法检查瘦身后的文件。") }
            if budget>0,size>budget {
                try FileManager.default.removeItem(at:temp)
                continue
            }
            try Task.checkCancellation()
            let verified=try OfficeParts(temp)
            guard doc.package.names==verified.package.names,doc.images==verified.images else {
                throw DeskError("文件内容不完整，已停止导出。")
            }
            for name in verified.package.names {
                try Task.checkCancellation()
                // Check every member's size and CRC in the newly written copy.
                try autoreleasepool { _=try verified.package.read(name) }
            }
            guard try stamp.sameContents(as:FileStamp(source)) else { throw DeskError("原件已更改，请重新打开。") }
            try Task.checkCancellation()
            try FileManager.default.moveItem(at:temp,to:output)
            return Summary(before:before,after:size,images:doc.images.count,changed:count)
        }
        throw limitError
    }

    private static func replacement(_ data:Data,for name:String,level:Level) throws -> Data? {
        try Task.checkCancellation()
        let png=name.lowercased().hasSuffix(".png")
        let type=png ? UTType.png.identifier : UTType.jpeg.identifier
        guard data.count>=16_384,let input=CGImageSourceCreateWithData(data as CFData,nil),
              CGImageSourceGetCount(input)==1,CGImageSourceGetType(input) as String? == type,
              let info=CGImageSourceCopyPropertiesAtIndex(input,0,nil) as? [CFString:Any],
              let w=info[kCGImagePropertyPixelWidth] as? Int,let h=info[kCGImagePropertyPixelHeight] as? Int,
              min(w,h)>=12,max(w,h)<=32_768,w*h<=96_000_000,
              (info[kCGImagePropertyDepth] as? Int ?? 8)<=8 else { return nil }
        let maxPixel=max(w,h)
        // Avoid upsampling and leave small logos or compact screenshots alone.
        guard maxPixel>level.edge || (!png && maxPixel>=800 && data.count>=300_000) else { return nil }
        let edge=min(maxPixel,level.edge)
        let args:[CFString:Any]=[kCGImageSourceCreateThumbnailFromImageAlways:true,
                                 kCGImageSourceCreateThumbnailWithTransform:false,
                                 kCGImageSourceThumbnailMaxPixelSize:edge,
                                 kCGImageSourceShouldCacheImmediately:true]
        guard let image=CGImageSourceCreateThumbnailAtIndex(input,0,args as CFDictionary),
              image.colorSpace?.model == .rgb || image.colorSpace?.model == .monochrome,
              CGImageSourceGetStatusAtIndex(input,0) == .statusComplete,
              abs(Double(image.width)/Double(w)-Double(image.height)/Double(h))<=1.1/Double(min(w,h)),
              max(image.width,image.height)<=edge else { return nil }
        try Task.checkCancellation()
        let orientation=info[kCGImagePropertyOrientation] as? Int ?? 1
        guard (1...8).contains(orientation) else { return nil }
        let result=NSMutableData()
        guard let writer=CGImageDestinationCreateWithData(result,type as CFString,1,nil) else { return nil }
        var settings=[CFString:Any]()
        if orientation != 1 { settings[kCGImagePropertyOrientation]=orientation }
        if !png { settings[kCGImageDestinationLossyCompressionQuality]=level.quality }
        if let x=info[kCGImagePropertyDPIWidth] as? Double,let y=info[kCGImagePropertyDPIHeight] as? Double,
           (1...24_000).contains(x),(1...24_000).contains(y) {
            settings[kCGImagePropertyDPIWidth]=max(1,x*Double(image.width)/Double(w))
            settings[kCGImagePropertyDPIHeight]=max(1,y*Double(image.height)/Double(h))
        }
        CGImageDestinationAddImage(writer,image,settings as CFDictionary)
        guard CGImageDestinationFinalize(writer),result.length>0,result.length<data.count,
              let check=CGImageSourceCreateWithData(result,nil),
              CGImageSourceGetType(check) as String? == type,CGImageSourceGetCount(check)==1,
              let final=CGImageSourceCopyPropertiesAtIndex(check,0,nil) as? [CFString:Any],
              final[kCGImagePropertyPixelWidth] as? Int==image.width,final[kCGImagePropertyPixelHeight] as? Int==image.height,
              (final[kCGImagePropertyOrientation] as? Int ?? 1)==orientation,
              (info[kCGImagePropertyHasAlpha] as? Bool != true || final[kCGImagePropertyHasAlpha] as? Bool==true)
        else { return nil }
        return result as Data
    }
}
