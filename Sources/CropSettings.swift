import SwiftUI

struct CropDimensions {
    let width:Double, height:Double
    let unit:String
    let id:UUID
    let values:[String]
    init(_ sheet:Sheet) throws {
        let size = try PDFEngine.dimensions(sheet.fullPage)
        let factor:Double = sheet.isPicture ? 1 : 25.4 / 72
        let w = size.width * factor, h = size.height * factor
        guard w.isFinite,h.isFinite,w > 0,h > 0 else { throw DeskError("页面尺寸无效。") }
        width = w
        height = h
        id = sheet.id
        unit = sheet.isPicture ? "px" : "mm"
        let crop = sheet.crop
        values = [crop.minY*h,(1-crop.maxY)*h,crop.minX*w,(1-crop.maxX)*w].map {
            String(format:sheet.isPicture ? "%.0f" : "%.2f",max(0,$0))
        }
    }
    func rect(top:String,bottom:String,left:String,right:String) throws -> CGRect {
        func number(_ input:String) throws -> Double {
            let text = input.trimmingCharacters(in:.whitespaces).replacingOccurrences(of:",",with:".")
            guard let n = Double(text), n.isFinite, n >= 0, (unit != "px" || n.rounded() == n) else {
                throw DeskError(unit == "px" ? "请输入非负整数像素。" : "请输入非负边距。")
            }
            return n
        }
        let t = try number(top), b = try number(bottom), l = try number(left), r = try number(right)
        let edge = unit == "px" ? 1.0 : 0.1
        guard width-l-r >= edge,height-t-b >= edge else { throw DeskError("边距超出页面，请调小。") }
        return CGRect(x:l/width,y:t/height,width:(width-l-r)/width,height:(height-t-b)/height)
    }
}

struct CropSettings: View {
    @EnvironmentObject var desk:Desk
    let page:Sheet
    @LocalState private var settings:CropDimensions?
    var body:some View {
        VStack(alignment:.leading,spacing:10) {
            Text("裁剪").font(.system(size:13,weight:.semibold))
            HStack {
                Button("去白边") { desk.trim(all:false) }
                Spacer()
                Button("精确…") {
                    do { settings = try CropDimensions(page) }
                    catch { desk.error = error.localizedDescription }
                }
                .popover(isPresented:Binding(get:{ settings != nil },set:{ if !$0 { settings = nil } })) {
                    if let value = settings {
                        MarginEditor(dimensions:value,fields:value.values) { box in
                            desk.setCrop(box,for:value.id)
                            settings = nil
                        }
                    }
                }
                Spacer()
                Button("重置") { desk.setCrop(Sheet.full,for:page.id) }.disabled(!page.hasCrop)
            }
            if desk.pages.count > 1 {
                Menu {
                    Button("逐页检测") { desk.trim(all:true) }
                    Button("统一选框") { desk.trim(all:true,uniform:true) }
                } label: {
                    Text(desk.options.range.isEmpty ? "批量去白边" : "选中页去白边").frame(maxWidth:.infinity)
                } primaryAction: {
                    desk.trim(all:true)
                }.help("默认逐页检测。统一选框会保留各页正文所需的最大范围，已有裁剪不会扩大。")
                Menu {
                    Button("全部页面") { desk.cropAll() }
                    if !desk.explicitRange.isEmpty {
                        Button("仅选中页") { desk.cropAll(.selection) }
                    }
                    Button(desk.index.isMultiple(of:2) ? "仅奇数页" : "仅偶数页") { desk.cropAll(.parity) }
                    Button("全部页面，奇偶左右镜像") { desk.cropAll(.alternating) }
                } label: { Text("同步选框").frame(maxWidth:.infinity) }
                    .help("按相同的比例裁剪其他页")
            }
        }
    }
}

private struct MarginEditor:View {
    @Environment(\.dismiss) private var dismiss
    let dimensions:CropDimensions
    @LocalState var fields:[String]
    var save:(CGRect)->Void
    private var size:String {
        String(format:"%.2f × %.2f",dimensions.width,dimensions.height) + " " + dimensions.unit
    }
    private var region:Result<CGRect,Error> {
        Result { try dimensions.rect(top:fields[0],bottom:fields[1],left:fields[2],right:fields[3]) }
    }
    private func line(_ position:Int,_ label:String) -> some View {
        HStack(spacing:6) {
            Text(label).foregroundStyle(Color.dim)
            TextField(label,text:$fields[position]).frame(width:78).multilineTextAlignment(.trailing)
                .accessibilityLabel(label + "边距")
        }
    }
    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            HStack {
                Text("裁去边距").font(.headline)
                Spacer()
                Text(size).monospacedDigit().font(.callout).foregroundStyle(Color.dim)
            }
            HStack { line(0,"上"); Spacer(); line(1,"下") }
            HStack { line(2,"左"); Spacer(); line(3,"右") }
            if case .failure(let error) = region {
                Text(error.localizedDescription).font(.callout).foregroundStyle(.orange)
            }
            HStack {
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("应用") {
                    if case .success(let rect) = region { save(rect) }
                }.keyboardShortcut(.defaultAction).disabled((try? region.get()) == nil)
            }
        }.frame(width:267).padding(18)
    }
}

struct ClipOutputControl:View {
    @EnvironmentObject var desk:Desk
    var body:some View {
        VStack(alignment:.leading,spacing:6) {
            Toggle("只保留框内图像",isOn:$desk.options.clipToPixels)
            Text(desk.options.clipToPixels ? "仅导出所见图像，移除原文字层。" : "保留原内容，框外可恢复。")
                .font(.caption).foregroundStyle(Color.dim).fixedSize(horizontal:false,vertical:true)
        }
    }
}
