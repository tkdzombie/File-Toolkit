import AppKit

/// Only original orthogonal placements can be represented by a lossless
/// rearrangement of pixels. Leave skewed and oblique art untouched.
struct ImagePlacement:Equatable {
    let path:[String]
    private let orientation:CGAffineTransform
    init?(name:String,matrix:CGAffineTransform,through parents:[String]=[]) {
        let w = hypot(matrix.a,matrix.b), h = hypot(matrix.c,matrix.d)
        guard w.isFinite, h.isFinite, w>0, h>0 else { return nil }
        let components = [matrix.a/w,matrix.b/w,matrix.c/h,matrix.d/h]
        guard components.allSatisfy({abs($0.rounded()-$0) < 0.00001}) else { return nil }
        let m = components.map { $0.rounded() }
        guard abs(m[0]*m[3]-m[1]*m[2]) == 1 else { return nil }
        self.path = parents+[name]
        orientation = CGAffineTransform(a:m[0],b:m[1],c:m[2],d:m[3],tx:0,ty:0)
    }
    func orient(_ source:CGImage) throws -> CGImage {
        try Self.transform(source,by:orientation)
    }
    static func transform(_ source:CGImage,by matrix:CGAffineTransform,opacity:CGFloat = 1) throws -> CGImage {
        if matrix == .identity && opacity == 1 { return source }
        let input = CGRect(x:0,y:0,width:source.width,height:source.height)
        let box = input.applying(matrix)
        guard box.width > 0, box.height > 0, box.width < 50_000, box.height < 50_000, box.width*box.height <= 58_000_000,
              let space = CGColorSpace(name:CGColorSpace.sRGB),
              let ctx = CGContext(data:nil,width:Int(box.width),height:Int(box.height),bitsPerComponent:8,bytesPerRow:0,
                  space:space,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw DeskError("无法创建插图画布，请换用较小的图片。")
        }
        ctx.setShouldAntialias(false)
        ctx.interpolationQuality = .none
        ctx.clear(CGRect(origin:.zero,size:box.size))
        ctx.setAlpha(opacity)
        ctx.translateBy(x:-box.minX,y:-box.minY)
        ctx.concatenate(matrix)
        ctx.draw(source,in:input)
        guard let result = ctx.makeImage() else { throw DeskError("图片处理失败。") }
        return result
    }
}

struct PictureEdit:Equatable {
    var crop = Sheet.full
    var flipX = false
    var flipY = false
    var opacity:CGFloat = 1

    func pixels(_ image:CGImage) throws -> CGRect {
        try pixels(in:CGSize(width:image.width,height:image.height))
    }
    func pixels(in size:CGSize) throws -> CGRect {
        guard (0.05...1).contains(opacity), crop.width > 0, crop.height > 0, Sheet.full.contains(crop) else {
            throw DeskError("请检查插图的裁剪范围和透明度。")
        }
        let w = size.width, h = size.height
        let x = (crop.minX*w).rounded(), y = (crop.minY*h).rounded()
        let box = CGRect(x:x,y:y,width:(crop.maxX*w).rounded()-x,height:(crop.maxY*h).rounded()-y)
        guard !box.isEmpty else { throw DeskError("请扩大选区，至少保留一个像素。") }
        return box
    }
    func render(_ image:CGImage,in frame:CGRect) throws -> (image:CGImage,frame:CGRect) {
        let rect = try pixels(image)
        guard let part = image.cropping(to:rect) else { throw DeskError("无法读取插图选区。") }
        let w = frame.width/CGFloat(image.width), h = frame.height/CGFloat(image.height)
        let placed = CGRect(x:frame.minX+rect.minX*w,y:frame.minY+rect.minY*h,
                            width:rect.width*w,height:rect.height*h)
        let transform = CGAffineTransform(scaleX:flipX ? -1:1,y:flipY ? -1:1)
        return (try ImagePlacement.transform(part,by:transform,opacity:opacity),placed)
    }
}

struct PictureDraft:Identifiable {
    let id = UUID()
    let layer:EditableContent
    let item:EditableContent.Item
    let pixels:CGSize
    let preview:NSImage
    var edit = PictureEdit()
    var issue:String?
    var copied = false
    static func read(_ item:EditableContent.Item,layer:EditableContent) throws -> Self {
        let original = try layer.illustration(for:item.id)
        let pixels = CGSize(width:original.width,height:original.height)
        let size = CGSize(width:item.box.width*layer.size.width,height:item.box.height*layer.size.height)
        let k = min(1,1800/max(pixels.width,pixels.height))
        let preview:CGImage
        if k < 1 {
            let w = max(1,Int((pixels.width*k).rounded())), h = max(1,Int((pixels.height*k).rounded()))
            guard let ctx = CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:0,
                space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else {
                throw DeskError("无法生成插图预览。")
            }
            ctx.interpolationQuality = .high
            ctx.draw(original,in:CGRect(x:0,y:0,width:w,height:h))
            guard let result = ctx.makeImage() else { throw DeskError("无法绘制插图。") }
            preview = result
        } else { preview = original }
        return PictureDraft(layer:layer,item:item,pixels:pixels,preview:NSImage(cgImage:preview,size:size))
    }
    func png(_ edit:PictureEdit) throws -> Data {
        let image = try edit.render(layer.illustration(for:item.id),in:item.box).image
        try Task.checkCancellation()
        guard let bytes = NSBitmapImageRep(cgImage:image).representation(using:.png,properties:[:]) else {
            throw DeskError("无法生成 PNG。")
        }
        return bytes
    }
}

extension Desk {
    func openIllustration(_ item:EditableContent.Item,layer:EditableContent) {
        guard activeDraft == nil, accepts(item,layer:layer), content?.selected == item.id, item.image != nil,
              let current else { return }
        let key = ContentSession.Key(current)
        busy = "正在读取原始插图…"
        Task {
            defer { busy = nil }
            do {
                let draft = try await background { try PictureDraft.read(item,layer:layer) }
                guard self.current.map(ContentSession.Key.init) == key, tool == .edit,
                      content?.layer === layer, content?.selected == item.id else { return }
                editPicture = draft
            } catch is CancellationError { toast("已停止") }
            catch { self.error = error.localizedDescription }
        }
    }
    func copyIllustration(to board:NSPasteboard = .general) {
        guard let draft = editPicture, content?.selected == draft.item.id, accepts(draft.item,layer:draft.layer) else { return }
        let copy = PendingImageCopy(board)
        busy = "正在拷贝图片…"
        editPicture?.issue = nil
        editPicture?.copied = false
        Task {
            defer { busy = nil }
            do {
                let png = try await background { try draft.png(draft.edit) }
                guard editPicture?.id == draft.id, editPicture?.edit == draft.edit,
                      content?.layer === draft.layer, content?.selected == draft.item.id,
                      content?.key == current.map(ContentSession.Key.init) else { return }
                guard try copy.publish(png) else {
                    editPicture?.issue = "剪贴板已更新，未覆盖新内容"
                    return
                }
                editPicture?.copied = true
            } catch is CancellationError { toast("已停止") }
            catch { if editPicture?.id == draft.id { editPicture?.issue = error.localizedDescription } }
        }
    }
}
