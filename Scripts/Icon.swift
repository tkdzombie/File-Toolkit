#!/usr/bin/env swift
// Run swift Scripts/Icon.swift to regenerate Resources/AppIcon.icns.
import AppKit

let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

func ink(_ rgb: Int, _ alpha: CGFloat = 1) -> CGColor {
    let values = [16, 8, 0].map { CGFloat((rgb >> $0) & 255) / 255 }
    return CGColor(colorSpace: colorSpace, components: values + [alpha])!
}

func tilePath() -> CGPath {
    let path = CGMutablePath()
    path.move(to: CGPoint(x: 512, y: 100))
    for quadrant in 0..<4 {
        let turn = CGAffineTransform(translationX: 512, y: 512).rotated(by: CGFloat(quadrant) * .pi / 2)
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y).applying(turn) }
        path.addLine(to: p(102, -412))
        path.addCurve(to: p(355, -355), control1: p(244, -412), control2: p(309, -397))
        path.addCurve(to: p(412, -102), control1: p(397, -309), control2: p(412, -244))
    }
    path.closeSubpath()
    return path
}

func render(pixels: Int) -> Data {
    let resolution = max(pixels, min(512, 8 * pixels))
    let scale = CGFloat(resolution) / 1024
    func bitmap(_ n: Int) -> CGContext {
        CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: 0,
                  space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    }
    let c = bitmap(resolution)
    c.translateBy(x: 0, y: CGFloat(resolution))
    c.scaleBy(x: scale, y: -scale)

    func gradient(_ shape: CGPath, _ colors: [CGColor], from: CGPoint, to: CGPoint) {
        c.saveGState()
        c.addPath(shape)
        c.clip()
        let fill = CGGradient(colorsSpace: colorSpace, colors: colors as CFArray, locations: nil)!
        c.drawLinearGradient(fill, start: from, end: to, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        c.restoreGState()
    }

    func depth(_ shape: CGPath, base: CGColor, offset: CGFloat, blur: CGFloat, tint: CGColor) {
        c.saveGState()
        // Quartz shadow parameters are in device space, even under the flipped transform.
        c.setShadow(offset: CGSize(width: 0, height: -offset * scale), blur: blur * scale, color: tint)
        c.addPath(shape)
        c.setFillColor(base)
        c.fillPath()
        c.restoreGState()
    }

    func highlight(_ shape: CGPath, _ color: CGColor, _ width: CGFloat) {
        c.saveGState()
        c.addPath(shape)
        c.clip()
        c.addPath(shape)
        c.setStrokeColor(color)
        c.setLineWidth(width * 2)
        c.strokePath()
        c.restoreGState()
    }

    let tile = tilePath()
    depth(tile, base: ink(0x3736A7), offset: 14, blur: 24, tint: ink(0x0C0B29, 0.28))
    gradient(tile, [ink(0x8B85FF), ink(0x5355D9), ink(0x382DC2)],
             from: CGPoint(x: 340, y: 100), to: CGPoint(x: 634, y: 924))
    c.saveGState()
    c.addPath(tile)
    c.clip()
    let glow = CGGradient(colorsSpace: colorSpace, colors: [ink(0x7877FF, 0.62), ink(0x7877FF, 0)] as CFArray, locations: nil)!
    c.drawRadialGradient(glow, startCenter: CGPoint(x: 150, y: 890), startRadius: 0,
                         endCenter: CGPoint(x: 150, y: 890), endRadius: 500, options: [])
    c.restoreGState()
    highlight(tile, ink(0xFFFFFF, 0.16), 4)
    highlight(tile, ink(0xFFFFFF, 0.32), 1.5)

    // Lavender backing sheet.
    c.saveGState()
    c.translateBy(x: 436, y: 530)
    c.rotate(by: -11.5 * .pi / 180)
    let back = CGPath(roundedRect: CGRect(x: -212, y: -237, width: 424, height: 474),
                      cornerWidth: 50, cornerHeight: 50, transform: nil)
    depth(back, base: ink(0xA5A0F0), offset: 21, blur: 31, tint: ink(0x140E79, 0.48))
    gradient(back, [ink(0xE7E4FF), ink(0xBFB8FF), ink(0xA9A4F7)],
             from: CGPoint(x: -170, y: -245), to: CGPoint(x: -80, y: 245))
    highlight(back, ink(0xFFFFFF, 0.57), 3)
    c.restoreGState()

    // Front page and the crease under the turned corner share the same diagonal.
    c.saveGState()
    c.translateBy(x: 562, y: 516)
    c.rotate(by: 7 * .pi / 180)
    let page = CGMutablePath()
    page.move(to: CGPoint(x: -162, y: -264))
    page.addLine(to: CGPoint(x: 63, y: -264))
    page.addQuadCurve(to: CGPoint(x: 96, y: -250), control: CGPoint(x: 82, y: -264))
    page.addLine(to: CGPoint(x: 204, y: -142))
    page.addQuadCurve(to: CGPoint(x: 218, y: -109), control: CGPoint(x: 218, y: -128))
    page.addLine(to: CGPoint(x: 218, y: 208))
    page.addArc(tangent1End: CGPoint(x: 218, y: 264), tangent2End: CGPoint(x: 162, y: 264), radius: 56)
    page.addLine(to: CGPoint(x: -162, y: 264))
    page.addArc(tangent1End: CGPoint(x: -218, y: 264), tangent2End: CGPoint(x: -218, y: 208), radius: 56)
    page.addLine(to: CGPoint(x: -218, y: -208))
    page.addArc(tangent1End: CGPoint(x: -218, y: -264), tangent2End: CGPoint(x: -162, y: -264), radius: 56)
    page.closeSubpath()
    depth(page, base: ink(0xF0F0FF), offset: 24, blur: 38, tint: ink(0x16136E, 0.42))
    depth(page, base: ink(0xF0F0FF), offset: 5, blur: 9, tint: ink(0x231871, 0.20))
    gradient(page, [ink(0xFFFFFF), ink(0xFCFCFF), ink(0xE7EAFF)],
             from: CGPoint(x: -112, y: -254), to: CGPoint(x: 45, y: 264))
    let fold = CGMutablePath()
    fold.move(to: CGPoint(x: 63, y: -264))
    fold.addQuadCurve(to: CGPoint(x: 79, y: -246), control: CGPoint(x: 79, y: -264))
    fold.addLine(to: CGPoint(x: 79, y: -173))
    fold.addQuadCurve(to: CGPoint(x: 127, y: -125), control: CGPoint(x: 79, y: -125))
    fold.addLine(to: CGPoint(x: 200, y: -125))
    fold.addQuadCurve(to: CGPoint(x: 218, y: -109), control: CGPoint(x: 218, y: -125))
    fold.addLine(to: CGPoint(x: 218, y: -264))
    fold.closeSubpath()
    c.addPath(page)
    c.clip()
    depth(fold, base: ink(0xBFBFFF), offset: 9, blur: 13, tint: ink(0x242380, 0.25))
    gradient(fold, [ink(0x9B95EE), ink(0xCFD1FF), ink(0xE9E9FF)],
             from: CGPoint(x: 76, y: -117), to: CGPoint(x: 164, y: -207))
    highlight(page, ink(0xFFFFFF, 0.78), 3)

    let lineHeight: CGFloat = pixels <= 32 ? 47 : 34
    for (index, width) in [CGFloat(254), 254, 170].enumerated() {
        let y = CGFloat(index) * 88 - 66
        let line = CGPath(roundedRect: CGRect(x: -127, y: y - lineHeight / 2, width: width, height: lineHeight),
                          cornerWidth: lineHeight / 2, cornerHeight: lineHeight / 2, transform: nil)
        gradient(line, [ink(0x514FD1), ink(0x726FE8)], from: CGPoint(x: -125, y: y), to: CGPoint(x: 123, y: y))
    }
    c.restoreGState()
    let result = bitmap(pixels)
    result.interpolationQuality = .high
    result.draw(c.makeImage()!, in: CGRect(x: 0, y: 0, width: pixels, height: pixels))
    return NSBitmapImageRep(cgImage: result.makeImage()!).representation(using: .png, properties: [:])!
}

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
let out = root.appendingPathComponent("Resources/AppIcon.icns")
let files = FileManager.default
let set = files.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).iconset")
try files.createDirectory(at: set, withIntermediateDirectories: true)
defer { try? files.removeItem(at: set) }
for points in [16, 32, 128, 256, 512] {
    for factor in 1...2 {
        let suffix = factor == 2 ? "@2x" : ""
        let name = "icon_\(points)x\(points)\(suffix).png"
        try render(pixels: points * factor).write(to: set.appendingPathComponent(name))
    }
}
let command = Process()
command.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
command.arguments = ["--convert", "icns", "--output", out.path, set.path]
try command.run()
command.waitUntilExit()
if command.terminationStatus != 0 { throw CocoaError(.fileWriteUnknown) }
