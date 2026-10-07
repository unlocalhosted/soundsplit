#!/usr/bin/env swift
// Renders the DMG window background: the app icon's "Night glass" look (deep indigo body, a
// soft top-left light, indigo/teal backlight pooled under the two icon wells) with a frosted
// glass arrow from the app to Applications, and a one-line hint. Finder draws icon labels in
// dark text on any picture background (even in Dark Mode), so each label sits on a light
// frosted caption plate.
//
//   swift scripts/gen-dmg-background.swift     # → Resources/DMG/background.tiff (1x + 2x)
//
// Geometry is shared with scripts/dmg-layout.py: 128 pt icons centred at (160, 180) and
// (480, 180) in Finder's top-left content coordinates, labels centred near y 263. The picture is
// taller than the window's content (bars a user keeps on, like the path bar, eat into it) and is
// anchored top-left, so extra height only ever crops calm gradient. Deterministic output.

import AppKit
import CoreImage

let width: CGFloat = 640, height: CGFloat = 520
let appCenter = CGPoint(x: 160, y: 180), appsCenter = CGPoint(x: 480, y: 180)   // top-left origin
let labelCenterOffset: CGFloat = 83   // label centre below the icon centre at 128 pt icons, 13 pt text

let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: a)
}
func gradient(_ stops: [(CGColor, CGFloat)]) -> CGGradient {
    CGGradient(colorsSpace: sRGB, colors: stops.map(\.0) as CFArray, locations: stops.map(\.1))!
}

func render(scale: CGFloat) -> CGImage {
    let px = Int(width * scale), py = Int(height * scale)
    let c = CGContext(data: nil, width: px, height: py, bitsPerComponent: 8, bytesPerRow: 0, space: sRGB,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.scaleBy(x: scale, y: scale)
    // Work in Finder's top-left coordinates.
    c.translateBy(x: 0, y: height); c.scaleBy(x: 1, y: -1)

    // Body: the icon's night tile, top-left → bottom-right.
    c.drawLinearGradient(gradient([(rgb(0x2A2D55), 0), (rgb(0x171A37), 0.5), (rgb(0x0B0D1E), 1)]),
                         start: .zero, end: CGPoint(x: width, y: 420), options: [.drawsAfterEndLocation])
    // Fixed top-left light.
    c.drawRadialGradient(gradient([(rgb(0xFFFFFF, 0.10), 0), (rgb(0xFFFFFF, 0), 1)]),
                         startCenter: CGPoint(x: 80, y: -40), startRadius: 0, endCenter: CGPoint(x: 80, y: -40), endRadius: 420, options: [])
    // Backlight under each icon: indigo for the app (the source), teal for its destination.
    c.drawRadialGradient(gradient([(rgb(0x6366F1, 0.30), 0), (rgb(0x6366F1, 0), 1)]),
                         startCenter: appCenter, startRadius: 0, endCenter: appCenter, endRadius: 150, options: [])
    c.drawRadialGradient(gradient([(rgb(0x14B8A6, 0.24), 0), (rgb(0x14B8A6, 0), 1)]),
                         startCenter: appsCenter, startRadius: 0, endCenter: appsCenter, endRadius: 150, options: [])

    // Frosted glass wells the icons sit in.
    for center in [appCenter, appsCenter] {
        let well = CGRect(x: center.x - 92, y: center.y - 92, width: 184, height: 196)
        let path = CGPath(roundedRect: well, cornerWidth: 34, cornerHeight: 34, transform: nil)
        c.saveGState()
        c.addPath(path); c.clip()
        c.drawLinearGradient(gradient([(rgb(0xFFFFFF, 0.075), 0), (rgb(0xFFFFFF, 0.025), 1)]),
                             start: CGPoint(x: well.minX, y: well.minY), end: CGPoint(x: well.maxX, y: well.maxY), options: [])
        c.restoreGState()
        c.addPath(path); c.setStrokeColor(rgb(0xFFFFFF, 0.10)); c.setLineWidth(1); c.strokePath()
        // Spec line on the upper edge.
        c.saveGState()
        c.addPath(path); c.clip()
        let spec = CGPath(roundedRect: well.insetBy(dx: 0.5, dy: 0.5), cornerWidth: 33.5, cornerHeight: 33.5, transform: nil)
        c.addPath(spec); c.setLineWidth(1); c.replacePathWithStrokedPath(); c.clip()
        c.drawLinearGradient(gradient([(rgb(0xFFFFFF, 0.28), 0), (rgb(0xFFFFFF, 0), 0.35)]),
                             start: CGPoint(x: well.minX, y: well.minY), end: CGPoint(x: well.minX, y: well.maxY), options: [])
        c.restoreGState()
    }

    // Light frosted caption plates under Finder's (always dark) icon labels.
    for center in [appCenter, appsCenter] {
        let plate = CGRect(x: center.x - 66, y: center.y + labelCenterOffset - 12, width: 132, height: 24)
        let path = CGPath(roundedRect: plate, cornerWidth: 12, cornerHeight: 12, transform: nil)
        c.saveGState()
        c.setShadow(offset: CGSize(width: 0, height: 2), blur: 6, color: rgb(0x000000, 0.35))
        c.addPath(path); c.setFillColor(rgb(0xE9EBF4, 0.90)); c.fillPath()
        c.restoreGState()
        c.saveGState()
        c.addPath(path); c.clip()
        c.drawLinearGradient(gradient([(rgb(0xFFFFFF, 0.55), 0), (rgb(0xFFFFFF, 0), 0.5), (rgb(0xB4BCCC, 0.25), 1)]),
                             start: CGPoint(x: 0, y: plate.minY), end: CGPoint(x: 0, y: plate.maxY), options: [])
        c.restoreGState()
        c.addPath(path); c.setStrokeColor(rgb(0xFFFFFF, 0.6)); c.setLineWidth(0.5); c.strokePath()
    }

    // Glass arrow: a tapered shaft with a rounded head, indigo → teal along its length.
    let y = appCenter.y, x0: CGFloat = 270, x1: CGFloat = 370
    let arrow = CGMutablePath()
    arrow.move(to: CGPoint(x: x0, y: y))
    arrow.addLine(to: CGPoint(x: x1, y: y))
    arrow.move(to: CGPoint(x: x1 - 15, y: y - 15))
    arrow.addLine(to: CGPoint(x: x1, y: y))
    arrow.addLine(to: CGPoint(x: x1 - 15, y: y + 15))
    let stroked = arrow.copy(strokingWithWidth: 7, lineCap: .round, lineJoin: .round, miterLimit: 4)
    // Pooled shadow down-right.
    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: 4), blur: 10, color: rgb(0x000000, 0.45))
    c.addPath(stroked); c.setFillColor(rgb(0x0B0D1E, 0.6)); c.fillPath()
    c.restoreGState()
    c.saveGState()
    c.addPath(stroked); c.clip()
    c.drawLinearGradient(gradient([(rgb(0xA5ABFB, 0.95), 0), (rgb(0xE6E8F2, 0.92), 0.5), (rgb(0x7FE6D7, 0.95), 1)]),
                         start: CGPoint(x: x0, y: y), end: CGPoint(x: x1, y: y), options: [])
    // Top spec, bottom shade.
    c.drawLinearGradient(gradient([(rgb(0xFFFFFF, 0.55), 0), (rgb(0xFFFFFF, 0), 0.45), (rgb(0x0B0D1E, 0), 0.6), (rgb(0x0B0D1E, 0.28), 1)]),
                         start: CGPoint(x: 0, y: y - 18), end: CGPoint(x: 0, y: y + 18), options: [])
    c.restoreGState()

    // Hint.
    let text = NSAttributedString(string: "Drag SoundSplit to Applications", attributes: [
        .font: NSFont.systemFont(ofSize: 13, weight: .medium),
        .foregroundColor: NSColor(srgbRed: 0.86, green: 0.88, blue: 0.95, alpha: 0.62),
        .kern: 0.1,
    ])
    let size = text.size()
    let ns = NSGraphicsContext(cgContext: c, flipped: true)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = ns
    text.draw(at: CGPoint(x: (width - size.width) / 2, y: 296))
    NSGraphicsContext.restoreGraphicsState()
    return c.makeImage()!
}

let projectDir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
let outDir = projectDir.appendingPathComponent("Resources/DMG")
try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
let tiff = outDir.appendingPathComponent("background.tiff")
// One TIFF carrying 1x (72 dpi) and 2x (144 dpi) reps, so Finder picks the sharp one on Retina.
let dest = CGImageDestinationCreateWithURL(tiff as CFURL, "public.tiff" as CFString, 2, nil)!
for scale in [1.0, 2.0] as [CGFloat] {
    let dpi = 72 * scale
    CGImageDestinationAddImage(dest, render(scale: scale), [
        kCGImagePropertyDPIWidth: dpi, kCGImagePropertyDPIHeight: dpi,
        kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFCompression: 5],   // LZW
    ] as CFDictionary)
}
guard CGImageDestinationFinalize(dest) else { fatalError("could not write \(tiff.path)") }
print("Wrote \(tiff.path)")
