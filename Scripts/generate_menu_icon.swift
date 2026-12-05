// Generates Resources/MenuIcon.tiff, matching Apple's own input-menu icons (e.g. TCIM's zhuyin.tiff):
// a full-bleed 16pt rounded square, the glyph knocked out in a regular-weight font and centered on its
// ink bounds (~11pt tall). macOS treats it as a template and tints it. Run: swift Scripts/generate_menu_icon.swift
import AppKit
import CoreText

let glyph = "混"
let scriptDir = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
let out = scriptDir.deletingLastPathComponent().appendingPathComponent("Resources/MenuIcon.tiff")

let ptWidth: CGFloat = 22
let ptHeight: CGFloat = 16
let cornerRadius: CGFloat = 4.0   // matches Apple's native 注 / A capsule badge (44x32 @2x)
let inkHeight: CGFloat = 9.5      // generous padding matching native 注 / A

func glyphPath() -> CGPath {
    let font = CTFontCreateWithName("PingFangTC-Regular" as CFString, 100, nil)
    let line = CTLineCreateWithAttributedString(
        NSAttributedString(string: glyph, attributes: [.font: font]) as CFAttributedString)
    let path = CGMutablePath()
    for run in CTLineGetGlyphRuns(line) as! [CTRun] {
        let count = CTRunGetGlyphCount(run)
        var glyphs = [CGGlyph](repeating: 0, count: count)
        var positions = [CGPoint](repeating: .zero, count: count)
        CTRunGetGlyphs(run, CFRange(location: 0, length: count), &glyphs)
        CTRunGetPositions(run, CFRange(location: 0, length: count), &positions)
        for (g, p) in zip(glyphs, positions) {
            if let gp = CTFontCreatePathForGlyph(font, g, nil) {
                path.addPath(gp, transform: CGAffineTransform(translationX: p.x, y: p.y))
            }
        }
    }
    // Scale to the target ink height and center the ink box in the icon.
    let box = path.boundingBoxOfPath
    let scale = inkHeight / box.height
    var t = CGAffineTransform(translationX: ptWidth / 2, y: ptHeight / 2)
        .scaledBy(x: scale, y: scale)
        .translatedBy(x: -box.midX, y: -box.midY)
    return path.copy(using: &t)!
}

func render(scale: CGFloat, path: CGPath, solidBackground: Bool) -> NSBitmapImageRep {
    let pxW = Int(ptWidth * scale)
    let pxH = Int(ptHeight * scale)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pxW, pixelsHigh: pxH, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: ptWidth, height: ptHeight)
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!.cgContext  // already maps points to pixels via rep.size
    ctx.setFillColor(NSColor.black.cgColor)
    if solidBackground {
        ctx.addPath(CGPath(roundedRect: CGRect(x: 0, y: 0, width: ptWidth, height: ptHeight),
                           cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil))
        ctx.fillPath()
        // Knock the glyph out so the menu's background shows through.
        ctx.setBlendMode(.destinationOut)
    }
    ctx.addPath(path)
    ctx.fillPath()
    return rep
}

let path = glyphPath()
let menuReps = [render(scale: 1, path: path, solidBackground: true), render(scale: 2, path: path, solidBackground: true)]
guard let menuData = NSBitmapImageRep.tiffRepresentationOfImageReps(in: menuReps, using: .lzw, factor: 0) else {
    fatalError("TIFF encoding failed")
}
try menuData.write(to: out)
print("Wrote \(out.path)")

let pillOut = out.deletingLastPathComponent().appendingPathComponent("PillIcon.tiff")
let pillReps = [render(scale: 1, path: path, solidBackground: false), render(scale: 2, path: path, solidBackground: false)]
guard let pillData = NSBitmapImageRep.tiffRepresentationOfImageReps(in: pillReps, using: .lzw, factor: 0) else {
    fatalError("TIFF encoding failed")
}
try pillData.write(to: pillOut)
print("Wrote \(pillOut.path)")
