#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

func drawAppIcon(size: Int) -> NSBitmapImageRep? {
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: size,
        pixelsHigh: size,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else {
        return nil
    }

    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }

    guard let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
    NSGraphicsContext.current = ctx
    let cg = ctx.cgContext

    let s = CGFloat(size)
    let scale = s / 1024.0

    // macOS Big Sur / Sonoma standard squircle inset & corner radius
    let inset = 84.0 * scale
    let iconRect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let cornerRadius = 196.0 * scale

    // Outer drop shadow
    cg.saveGState()
    cg.setShadow(
        offset: CGSize(width: 0, height: -18 * scale),
        blur: 36 * scale,
        color: NSColor(calibratedWhite: 0.0, alpha: 0.42).cgColor
    )
    let squirclePath = NSBezierPath(roundedRect: iconRect, xRadius: cornerRadius, yRadius: cornerRadius)
    // Solid brand indigo (matches Brand.indigo in MixduoSettingsView); flat colors only, no gradients.
    NSColor(srgbRed: 0.36, green: 0.36, blue: 0.95, alpha: 1.0).setFill()
    squirclePath.fill()
    cg.restoreGState()

    cg.saveGState()
    squirclePath.addClip()

    // Concept: two overlapping keycaps, ㄅ (Bopomofo) and A (English): one keyboard, two languages.
    func drawKeycap(center: CGPoint, side: CGFloat, degrees: CGFloat, top: NSColor, wall: NSColor,
                    glyph: String, glyphColor: NSColor, font: NSFont, stroke: CGFloat = 0) {
        cg.saveGState()
        cg.translateBy(x: center.x, y: center.y)
        cg.rotate(by: degrees * .pi / 180)
        let radius = side * 0.2
        let depth = side * 0.09
        // Soft flat shadow so the front key separates from the back key.
        cg.setShadow(offset: CGSize(width: 0, height: -depth * 0.6), blur: side * 0.08,
                     color: NSColor(calibratedWhite: 0, alpha: 0.28).cgColor)
        let wallRect = CGRect(x: -side / 2, y: -side / 2 - depth, width: side, height: side)
        wall.setFill()
        NSBezierPath(roundedRect: wallRect, xRadius: radius, yRadius: radius).fill()
        cg.setShadow(offset: .zero, blur: 0, color: nil)
        let topRect = CGRect(x: -side / 2, y: -side / 2, width: side, height: side)
        top.setFill()
        NSBezierPath(roundedRect: topRect, xRadius: radius, yRadius: radius).fill()

        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        let text = NSAttributedString(string: glyph, attributes: [
            .font: font, .foregroundColor: glyphColor, .paragraphStyle: paragraph,
            // Negative stroke = fill + outline; thickens thin Bopomofo strokes to match the bold "A".
            .strokeColor: glyphColor, .strokeWidth: -stroke
        ])
        let size = text.size()
        text.draw(in: CGRect(x: -size.width / 2, y: -size.height / 2 + side * 0.02, width: size.width, height: size.height))
        cg.restoreGState()
    }

    let key = 380 * scale
    drawKeycap(center: CGPoint(x: 395 * scale, y: 600 * scale), side: key, degrees: 9,
               top: NSColor(srgbRed: 0.98, green: 0.97, blue: 1.0, alpha: 1),
               wall: NSColor(srgbRed: 0.78, green: 0.78, blue: 0.9, alpha: 1),
               glyph: "ㄅ", glyphColor: NSColor(srgbRed: 0.27, green: 0.27, blue: 0.8, alpha: 1),
               font: NSFont(name: "PingFangTC-Semibold", size: 250 * scale) ?? NSFont.systemFont(ofSize: 250 * scale, weight: .heavy), stroke: 7)
    drawKeycap(center: CGPoint(x: 625 * scale, y: 420 * scale), side: key, degrees: -8,
               top: NSColor(srgbRed: 1.0, green: 0.48, blue: 0.36, alpha: 1),
               wall: NSColor(srgbRed: 0.8, green: 0.3, blue: 0.22, alpha: 1),
               glyph: "A", glyphColor: .white,
               font: NSFont.systemFont(ofSize: 240 * scale, weight: .black))

    cg.restoreGState()
    return rep
}

let scriptURL = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
let projectRoot = scriptURL.deletingLastPathComponent().deletingLastPathComponent()
let resourcesDir = projectRoot.appendingPathComponent("Resources", isDirectory: true)
let iconsetDir = resourcesDir.appendingPathComponent("BilingualBopomofo.iconset", isDirectory: true)
let outputIcns = resourcesDir.appendingPathComponent("BilingualBopomofo.icns")

let fm = FileManager.default
try fm.createDirectory(at: iconsetDir, withIntermediateDirectories: true)

let iconSpecs: [(name: String, pixels: Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024)
]

for spec in iconSpecs {
    guard let rep = drawAppIcon(size: spec.pixels),
          let pngData = rep.representation(using: .png, properties: [:]) else {
        fputs("Failed to render icon size \(spec.pixels)\n", stderr)
        exit(1)
    }
    let fileURL = iconsetDir.appendingPathComponent(spec.name)
    try pngData.write(to: fileURL)
}

let process = Process()
process.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
process.arguments = ["-c", "icns", iconsetDir.path, "-o", outputIcns.path]
try process.run()
process.waitUntilExit()

try? fm.removeItem(at: iconsetDir)

guard process.terminationStatus == 0, fm.fileExists(atPath: outputIcns.path) else {
    fputs("iconutil failed with status \(process.terminationStatus)\n", stderr)
    exit(1)
}

print("Generated high-resolution macOS icon at \(outputIcns.path)")
