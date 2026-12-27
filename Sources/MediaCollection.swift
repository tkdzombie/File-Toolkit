import Foundation
import CoreImage
import ImageIO
import UniformTypeIdentifiers

/// The gallery and the exporter share a private, immutable collection. No
/// second extraction on Save, no names from a document used as local paths.
final class MediaCollection {
    struct Picture:Identifiable {
        let id:Int
        let source:URL
        let page:Int?
        let url:URL
        let ext:String
        let revision:FileStamp
        let width:Int
        let height:Int
        let frames:Int
        let identical:Int
        var pixels:String { "\(width) × \(height)" }
        var format:String { ext.uppercased() }
        var detail:String { source.lastPathComponent + (page.map { " · 第 \($0) 页" } ?? "") }
        func check() throws {
            guard try revision.sameContents(as:FileStamp(url)) else { throw DeskError("图片预览已失效，请重新提取。") }
        }
        func thumbnail(edge:Int) throws -> CGImage {
            try Task.checkCancellation()
            try check()
            let args:[CFString:Any]=[kCGImageSourceCreateThumbnailFromImageAlways:true,
                                    kCGImageSourceCreateThumbnailWithTransform:true,
                                    kCGImageSourceThumbnailMaxPixelSize:max(1,min(edge,max(width,height))),
                                    kCGImageSourceShouldCacheImmediately:true]
            guard let input=CGImageSourceCreateWithURL(url as CFURL,nil),
                  let cg=CGImageSourceCreateThumbnailAtIndex(input,0,args as CFDictionary),
                  CGImageSourceGetStatusAtIndex(input,0) == .statusComplete else {
                throw DeskError("无法读取“\(source.lastPathComponent)”中的图片。")
            }
            try Task.checkCancellation()
            return cg
        }
        // ImageIO's thumbnail path uses fast JPEG chroma upsampling even
        // when asked for full-size pixels. Use Core Image's full decoder
        // when writing instead, including the tagged orientation.
        private static let context=CIContext(options:[.cacheIntermediates:false,.useSoftwareRenderer:true])
        func imageForPNG() throws -> CGImage {
            guard ext=="jpeg" || ext=="jpg" else { return try thumbnail(edge:max(width,height)) }
            try Task.checkCancellation()
            guard let image=CIImage(contentsOf:url,options:[.applyOrientationProperty:true]),
                  image.extent.size==CGSize(width:width,height:height) else {
                throw DeskError("无法按原图方向读取 JPEG，改用原格式导出。")
            }
            let rgb=image.colorSpace?.model == .rgb ? image.colorSpace : CGColorSpace(name:CGColorSpace.sRGB)
            guard let pixels=Self.context.createCGImage(image,from:image.extent,format:.RGBA8,colorSpace:rgb) else {
                throw DeskError("无法将 JPEG 转为 PNG，改用原格式导出。")
            }
            try Task.checkCancellation()
            return pixels
        }
    }

    private struct Input:Equatable {
        let id:UUID
        let original:URL
        let source:URL
        let index:Int
    }
    private let scratch:Scratch
    private let snapshot:InputSnapshot
    private let inputs:[Input]
    let images:[Picture]
    let skipped:Int
    let sources:[URL]
    let duplicates:Int
    deinit { scratch.clean() }

    /// A rendered Office file can represent only part of the source. Opening
    /// the ZIP in that case could restore discarded pages or covered areas.
    private static func validate(_ job:ExportJob) throws -> [Input] {
        guard job.tool == .extract,!job.pages.isEmpty else { throw DeskError("请添加 PDF、DOCX、XLSX 或 PPTX。") }
        for batch in job.bySource {
            guard let first=batch.first else { continue }
            let file=job.original(first)
            if file.pathExtension.lowercased()=="pdf" {
                guard batch.allSatisfy({ $0.isPDF && !$0.hasCrop && $0.notes.isEmpty &&
                    ($0.convertedFrom?.0.pathExtension.lowercased() ?? "pdf")=="pdf" }) else {
                    throw DeskError("已裁剪或标记的页面不能提取原图。只要可见区域，请用“转图片”。")
                }
            } else {
                guard OfficeParts.extensions.contains(file.pathExtension.lowercased()),
                      job.nativeOffice(batch) != nil,
                      batch.allSatisfy({ $0.source==file || $0.convertedFrom?.0==file }) else {
                    throw DeskError("提取图片需要完整的 DOCX、XLSX 或 PPTX。请撤销页面调整，或用“转图片”。")
                }
            }
        }
        return job.pages.map { Input(id:$0.id,original:job.original($0),source:$0.source,index:$0.index) }
    }

    fileprivate func check(_ job:ExportJob) throws {
        guard try inputs==Self.validate(job) else { throw DeskError("选择的文件或页码已变化，请重新提取。") }
        try snapshot.validate()
    }

    init(_ job:ExportJob,progress:(Int,Int)->Void={ _,_ in }) throws {
        try Task.checkCancellation()
        inputs=try Self.validate(job)
        snapshot=try InputSnapshot(job.pages)
        let area=try Scratch()
        var ready=false
        defer { if !ready { area.clean() } }
        let pdf=try PDFImages.Reader()
        var pictures=[Picture](),seen=[Int:[Int]](),inFile=[URL:Set<Int>]()
        var bytes=0,ignored=0,used=Set<URL>()
        var sources=[URL]()
        func add(_ data:Data,file:URL,page:Int?,ext:String,width:Int,height:Int,frames:Int=1) throws {
            try Task.checkCancellation()
            let key=data.hashValue
            var same:Picture?
            for i in seen[key] ?? [] where pictures[i].revision.size==data.count {
                if try Data(contentsOf:pictures[i].url,options:.mappedIfSafe)==data { same=pictures[i]; break }
            }
            let id=pictures.count
            let identical=same?.id ?? id
            if inFile[file]==nil { sources.append(file) }
            guard inFile[file,default:[]].insert(identical).inserted else { return }
            bytes+=data.count
            guard id<10_000,bytes<=4_000_000_000 else { throw DeskError("图片过多或过大，请分批提取。") }
            let url:URL,stamp:FileStamp
            if let same { url=same.url; stamp=same.revision }
            else {
                url=area.url("\(id).\(ext)")
                try data.write(to:url,options:.withoutOverwriting)
                guard let saved=try FileStamp(url),saved.regular,saved.size==data.count else {
                    throw DeskError("无法保存图片预览，请检查剩余空间。")
                }
                stamp=saved
                seen[key,default:[]].append(id)
            }
            pictures.append(Picture(id:id,source:file,page:page,url:url,ext:ext,revision:stamp,
                                    width:width,height:height,frames:frames,identical:identical))
        }
        for (i,page) in job.pages.enumerated() {
            try Task.checkCancellation()
            progress(i+1,job.pages.count)
            let file=job.original(page)
            if file.pathExtension.lowercased()=="pdf" {
                try pdf.read(page) { data,width,height in
                    try add(data,file:file,page:page.originalIndex+1,ext:"png",width:width,height:height)
                }
            } else if used.insert(file).inserted {
                let document=try OfficeParts(file)
                for part in try document.connectedImages() {
                    try Task.checkCancellation()
                    try autoreleasepool {
                        let data=try document.package.read(part)
                        let ext=(part as NSString).pathExtension.lowercased()
                        guard let info=Self.picture(data,ext:ext) else { ignored+=1; return }
                        try add(data,file:file,page:nil,ext:ext,width:info.0,height:info.1,frames:info.2)
                    }
                }
            }
        }
        try snapshot.validate()
        try Task.checkCancellation()
        guard !pictures.isEmpty else { throw DeskError("没有可提取的普通图片。可用“转图片”导出整页。") }
        self.images=pictures
        self.skipped=ignored
        self.sources=sources
        duplicates=pictures.lazy.filter { $0.id != $0.identical }.count
        scratch=area
        ready=true
    }

    private static func picture(_ data:Data,ext:String) -> (Int,Int,Int)? {
        guard let image=CGImageSourceCreateWithData(data as CFData,nil),
              let identifier=CGImageSourceGetType(image) as String?,let type=UTType(identifier),
              let expected=UTType(filenameExtension:ext),
              type==expected || (["heif","heic"].contains(ext) && type.conforms(to:.heif)),
              let info=CGImageSourceCopyPropertiesAtIndex(image,0,nil) as? [CFString:Any],
              let w=info[kCGImagePropertyPixelWidth] as? Int,let h=info[kCGImagePropertyPixelHeight] as? Int,
              min(w,h)>=1,max(w,h)<=32_768,w*h<=96_000_000 else { return nil }
        let n=CGImageSourceGetCount(image)
        let orientation=info[kCGImagePropertyOrientation] as? Int ?? 1
        guard (1...10_000).contains(n),(1...8).contains(orientation),
              CGImageSourceGetStatus(image) == .statusComplete else { return nil }
        return orientation>4 ? (h,w,n) : (w,h,n)
    }
}

struct MediaSelection {
    let collection:MediaCollection
    var chosen:Set<Int>
    var minEdge=0
    private var representatives=[Int:Int]()
    var oneCopy=false { didSet { chooseRepresentatives() } }
    var source:URL? { didSet { if source==nil { chooseRepresentatives() } } }
    var png=false
    init(_ collection:MediaCollection) {
        self.collection=collection
        chosen=Set(collection.images.indices)
    }
    // Capture the first *selected* instance when deduplication is enabled.
    // Keep it in place if the user then unchecks it. A hidden duplicate
    // must not jump in and undo that click.
    private mutating func chooseRepresentatives() {
        representatives.removeAll(keepingCapacity:true)
        guard oneCopy else { return }
        for item in collection.images where item.id != item.identical &&
            !chosen.contains(item.identical) && chosen.contains(item.id) && representatives[item.identical]==nil {
            representatives[item.identical]=item.id
        }
    }
    var visible:[MediaCollection.Picture] {
        collection.images.filter { item in
            (source==nil || item.source==source) && max(item.width,item.height)>=minEdge &&
            (!oneCopy || source != nil || (representatives[item.identical] ?? item.identical)==item.id)
        }
    }
    var included:[MediaCollection.Picture] { visible.filter { chosen.contains($0.id) } }
    func write(_ job:ExportJob,to output:URL,progress:(Int,Int)->Void) throws -> [String] {
        try collection.check(job)
        let picked=included
        guard !picked.isEmpty else { throw DeskError("请至少选一张图片。") }
        var names=[String]()
        for (index,item) in picked.enumerated() {
            try Task.checkCancellation()
            progress(index+1,picked.count)
            try autoreleasepool {
                try item.check()
                let prefix=String(format:"%04ld-",index+1)
                let page=item.page.map { "第\($0)页-" } ?? ""
                let ext=png ? "png" : item.ext
                let label=prefix+page+item.source.deletingPathExtension().lastPathComponent+"."+ext
                let target=ExportJob.available(in:output,name:label)
                if png {
                    let image=try item.imageForPNG()
                    guard image.width==item.width && image.height==item.height else {
                        throw DeskError("无法保留原图尺寸，改用原格式导出。")
                    }
                    let data=try PhotoEngine.data(image,codec:.png,dpi:72,quality:1)
                    try data.write(to:target,options:.withoutOverwriting)
                } else {
                    try FileManager.default.copyItem(at:item.url,to:target)
                }
                try item.check()
                names.append(target.lastPathComponent)
            }
        }
        try collection.check(job)
        return names
    }
}
