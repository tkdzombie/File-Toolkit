import AppKit
import CoreText

/// Read only the fixed typefaces shipped with the bundled office engine.
/// Styles belong to this CGContext. No machine-wide registration or font install.
enum DocumentFont {
    private static let fonts:[String:CGFont] = {
        guard let directory = WordConverter.includedFonts else { return [:] }
        var output = [String:CGFont]()
        for family in ["Carlito","Caladea","LiberationSans","LiberationSerif","LiberationMono","LiberationSansNarrow"] {
            for style in ["Regular","Italic","Bold","BoldItalic"] {
                let name = family+"-"+style
                let url = directory.appendingPathComponent(name+".ttf")
                if let data = CGDataProvider(url:url as CFURL), let font = CGFont(data) { output[name] = font }
            }
        }
        return output
    }()
    static func named(_ original:String,at size:CGFloat,bold:Bool) -> NSFont? {
        guard !original.isEmpty, !original.hasPrefix(".") else { return nil }
        if let face = NSFont(name:original,size:size) { return face }
        let key = original.lowercased().filter(\.isLetter)
        let family:String
        if key.hasPrefix("calibri") || key.hasPrefix("carlito") { family = "Carlito" }
        else if key.hasPrefix("cambria") || key.hasPrefix("caladea") { family = "Caladea" }
        else if key.hasPrefix("arialnarrow") || key.hasPrefix("liberationsansnarrow") { family = "LiberationSansNarrow" }
        else if key.hasPrefix("arial") || key.hasPrefix("liberationsans") { family = "LiberationSans" }
        else if key.hasPrefix("timesnewroman") || key.hasPrefix("liberationserif") { family = "LiberationSerif" }
        else if key.hasPrefix("couriernew") || key.hasPrefix("liberationmono") { family = "LiberationMono" }
        else { return nil }
        let italic = key.contains("italic") || key.contains("oblique")
        let style = bold ? (italic ? "BoldItalic":"Bold"):(italic ? "Italic":"Regular")
        guard let face = fonts[family+"-"+style] else { return nil }
        return CTFontCreateWithGraphicsFont(face,size,nil,nil) as NSFont
    }
}
