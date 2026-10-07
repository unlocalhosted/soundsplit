#!/usr/bin/env swift
// Renders the SoundSplit app icon (and its preview sheet) with Core Graphics + Core Image.
//
//   swift scripts/gen-app-icon.swift                 # iconset + icns + master PNG
//   swift scripts/gen-app-icon.swift --preview       # also docs/icons/app-icon-preview.png
//   swift scripts/gen-app-icon.swift --directions    # the three 256 px exploration renders
//
// The mark is the brand fork (Resources/Icons/Glass/app-mark.svg, 48 grid): a wave that splits
// into two paths. It is drawn as the same frosted-glass tubes as the in-app Glass icons
// (GlassStageRenderer): one fixed top-left light, a spec line on the upper edge, a shade line on
// the lower edge, a tinted shadow pooled down-right. The wave is untinted glass; each path is
// backlit by its destination accent, rising along the path (gradient only along a path, §4).
//
// Tile: Apple's macOS icon grid — 1024 canvas, 824 continuous-corner squircle (r 185.4) centred,
// 100 px margin holding the system-style drop shadow. 16 px and 32 px get a dedicated
// simplified drawing (thicker, flatter tubes on a larger mark) so the fork reads at Finder size.
// Output is deterministic (software Core Image renderer, no randomness).

import AppKit
import CoreImage
import SwiftUI

// MARK: - Palette (Tokens.swift: DeviceTransport.accent indigo / teal)

struct RGB { var r, g, b: CGFloat; var a: CGFloat = 1
    init(_ hex: UInt32, _ a: CGFloat = 1) {
        r = CGFloat((hex >> 16) & 0xFF) / 255; g = CGFloat((hex >> 8) & 0xFF) / 255; b = CGFloat(hex & 0xFF) / 255; self.a = a
    }
    init(r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat = 1) { self.r = r; self.g = g; self.b = b; self.a = a }
    func alpha(_ x: CGFloat) -> RGB { RGB(r: r, g: g, b: b, a: x) }
    func mix(_ o: RGB, _ t: CGFloat) -> RGB { RGB(r: r + (o.r - r) * t, g: g + (o.g - g) * t, b: b + (o.b - b) * t, a: a + (o.a - a) * t) }
    var cg: CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: a) }
}

let white = RGB(0xFFFFFF)
let indigo = RGB(0x6366F1), indigoLight = RGB(0x818CF8), indigoDeep = RGB(0x4F46E5)
let teal = RGB(0x14B8A6), tealLight = RGB(0x2DD4BF), tealDeep = RGB(0x0F766E)

enum Direction: String, CaseIterable { case frost, night, mesh }

// MARK: - Geometry

let canvas: CGFloat = 1024
let tileRect = CGRect(x: 100, y: 100, width: 824, height: 824)
let tileRadius: CGFloat = 185.4

func squircle(_ r: CGRect, _ radius: CGFloat) -> CGPath {
    RoundedRectangle(cornerRadius: radius, style: .continuous).path(in: r).cgPath
}

/// The brand fork on the 48 grid (Glass/app-mark.svg).
struct Mark {
    let wave: CGPath, upper: CGPath, lower: CGPath
    let waveWidth: CGFloat, pathWidth: CGFloat

    static let full: Mark = {
        let wave = CGMutablePath()
        // A sound wave that settles as it reaches the fork: crest, trough, a smaller crest.
        wave.move(to: .init(x: 4, y: 24))
        wave.addCurve(to: .init(x: 8.6, y: 15.5), control1: .init(x: 5.8, y: 24), control2: .init(x: 6.6, y: 15.5))
        wave.addCurve(to: .init(x: 14.4, y: 31.5), control1: .init(x: 10.8, y: 15.5), control2: .init(x: 12.2, y: 31.5))
        wave.addCurve(to: .init(x: 19.6, y: 20), control1: .init(x: 16.5, y: 31.5), control2: .init(x: 17.8, y: 20))
        wave.addCurve(to: .init(x: 23.6, y: 24), control1: .init(x: 21.2, y: 20), control2: .init(x: 22, y: 24))
        let up = CGMutablePath()
        up.move(to: .init(x: 23.6, y: 24)); up.addCurve(to: .init(x: 35, y: 12.6), control1: .init(x: 29.2, y: 24), control2: .init(x: 29, y: 12.6))
        up.addLine(to: .init(x: 44, y: 12.6))
        let lo = CGMutablePath()
        lo.move(to: .init(x: 23.6, y: 24)); lo.addCurve(to: .init(x: 35, y: 35.4), control1: .init(x: 29.2, y: 24), control2: .init(x: 29, y: 35.4))
        lo.addLine(to: .init(x: 44, y: 35.4))
        return Mark(wave: wave, upper: up, lower: lo, waveWidth: 4.6, pathWidth: 4.4)
    }()

    /// 16/32 px: one gentler crest-trough, wider gap between the destinations, heavier tubes.
    static let small: Mark = {
        let wave = CGMutablePath()
        wave.move(to: .init(x: 4.5, y: 24))
        wave.addCurve(to: .init(x: 10.5, y: 15), control1: .init(x: 6.5, y: 24), control2: .init(x: 7.5, y: 15))
        wave.addCurve(to: .init(x: 17.5, y: 33), control1: .init(x: 14, y: 15), control2: .init(x: 14, y: 33))
        wave.addCurve(to: .init(x: 23.5, y: 24), control1: .init(x: 20.5, y: 33), control2: .init(x: 21, y: 24))
        let up = CGMutablePath()
        up.move(to: .init(x: 23.5, y: 24)); up.addCurve(to: .init(x: 33.5, y: 12), control1: .init(x: 29, y: 24), control2: .init(x: 28, y: 12))
        up.addLine(to: .init(x: 42, y: 12))
        let lo = CGMutablePath()
        lo.move(to: .init(x: 23.5, y: 24)); lo.addCurve(to: .init(x: 33.5, y: 36), control1: .init(x: 29, y: 24), control2: .init(x: 28, y: 36))
        lo.addLine(to: .init(x: 42, y: 36))
        // 8 grid × 16 = 128 canvas units = 2 px at 16, 4 px at 32.
        return Mark(wave: wave, upper: up, lower: lo, waveWidth: 7.4, pathWidth: 8)
    }()
}

// MARK: - Raster helpers

let ci = CIContext(options: [.useSoftwareRenderer: true, .workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB)!])
let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

/// A y-down context in 1024-canvas units for a `px`-sized square bitmap.
func makeContext(_ px: Int, scale: CGFloat? = nil) -> CGContext {
    let c = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: sRGB,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.translateBy(x: 0, y: CGFloat(px)); c.scaleBy(x: 1, y: -1)
    let s = scale ?? CGFloat(px) / canvas
    c.scaleBy(x: s, y: s)
    c.setShouldAntialias(true); c.interpolationQuality = .high
    return c
}

func layer(_ px: Int, _ draw: (CGContext) -> Void) -> CGImage {
    let c = makeContext(px); draw(c); return c.makeImage()!
}

/// Gaussian blur; `sigma` in canvas units.
func blur(_ img: CGImage, _ sigma: CGFloat) -> CGImage {
    let s = sigma * CGFloat(img.width) / canvas
    guard s > 0.05 else { return img }
    let input = CIImage(cgImage: img)
    let out = input.clampedToExtent().applyingGaussianBlur(sigma: Double(s)).cropped(to: input.extent)
    // Clamp-to-extent smears edge pixels; our layers are transparent at the edges, so that is harmless.
    return ci.createCGImage(out, from: input.extent, format: .RGBA8, colorSpace: sRGB)!
}

/// Composite a full-canvas layer image back into `c` (device space, so it lands upright).
func put(_ img: CGImage, in c: CGContext, alpha: CGFloat = 1, blend: CGBlendMode = .normal) {
    c.saveGState()
    c.concatenate(c.ctm.inverted())
    c.setAlpha(alpha); c.setBlendMode(blend)
    c.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))
    c.restoreGState()
}

func linear(_ c: CGContext, _ stops: [(RGB, CGFloat)], from a: CGPoint, to b: CGPoint) {
    let g = CGGradient(colorsSpace: sRGB, colors: stops.map { $0.0.cg } as CFArray, locations: stops.map { $0.1 })!
    c.drawLinearGradient(g, start: a, end: b, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
}

func radial(_ c: CGContext, _ stops: [(RGB, CGFloat)], at p: CGPoint, radius: CGFloat) {
    let g = CGGradient(colorsSpace: sRGB, colors: stops.map { $0.0.cg } as CFArray, locations: stops.map { $0.1 })!
    c.drawRadialGradient(g, startCenter: p, startRadius: 0, endCenter: p, endRadius: radius, options: [.drawsAfterEndLocation])
}

/// Fill the stroke outline of `path` (canvas units) with a gradient.
func strokeGradient(_ c: CGContext, _ path: CGPath, width: CGFloat, _ stops: [(RGB, CGFloat)], from a: CGPoint, to b: CGPoint) {
    c.saveGState()
    c.addPath(path.copy(strokingWithWidth: width, lineCap: .round, lineJoin: .round, miterLimit: 10))
    c.clip()
    linear(c, stops, from: a, to: b)
    c.restoreGState()
}

func stroke(_ c: CGContext, _ path: CGPath, width: CGFloat, _ color: RGB) {
    c.saveGState()
    c.addPath(path); c.setStrokeColor(color.cg); c.setLineWidth(width); c.setLineCap(.round); c.setLineJoin(.round)
    c.strokePath()
    c.restoreGState()
}

// MARK: - Look per direction

struct Look {
    var tileStops: [(RGB, CGFloat)]          // top-left → bottom-right body
    var sheen: CGFloat                       // top-left light falling on the tile
    var rimSpec: CGFloat, rimShade: CGFloat  // edge light / edge shade
    var meshBehind: Bool                     // accents glow through the tile's frost from behind
    var tube: (RGB, RGB, RGB)                // untinted glass top → bottom (GlassMaterial.tube)
    var tubeLine: RGB
    var milk: RGB, milkAlpha: CGFloat
    var shade: RGB, shadeAlpha: CGFloat
    var castShadow: RGB
    var upper: (RGB, RGB), lower: (RGB, RGB) // backlight at the fork → at the destination
    var caustic: CGFloat

    static func of(_ d: Direction) -> Look {
        switch d {
        case .frost:
            return Look(tileStops: [(RGB(0xFBFCFE), 0), (RGB(0xEEF0F6), 0.55), (RGB(0xDCE0EA), 1)], sheen: 0.7, rimSpec: 1, rimShade: 0.10,
                        meshBehind: false,
                        tube: (white.alpha(0.97), RGB(0xE2E6F0, 0.9), RGB(0x98A1B5, 0.85)), tubeLine: RGB(0x0F1529, 0.18),
                        milk: RGB(0xF4F6FA), milkAlpha: 0.16, shade: RGB(0x0D1426), shadeAlpha: 0.17,
                        castShadow: RGB(0x101530, 0.30),
                        upper: (indigoLight.mix(white, 0.55), indigoDeep), lower: (tealLight.mix(white, 0.55), tealDeep), caustic: 0.55)
        case .night:
            return Look(tileStops: [(RGB(0x30335E), 0), (RGB(0x191C3A), 0.5), (RGB(0x0C0E20), 1)], sheen: 0.22, rimSpec: 0.65, rimShade: 0.35,
                        meshBehind: false,
                        tube: (white.alpha(0.95), RGB(0xDCE0EB, 0.74), RGB(0x8E96AE, 0.56)), tubeLine: white.alpha(0.22),
                        milk: RGB(0x8890A6), milkAlpha: 0.12, shade: RGB(0x000000), shadeAlpha: 0.3,
                        castShadow: RGB(0x000000, 0.55),
                        upper: (indigoLight.mix(white, 0.45), RGB(0x6D70F5)), lower: (tealLight.mix(white, 0.45), RGB(0x19C2AE)), caustic: 0.8)
        case .mesh:
            return Look(tileStops: [(RGB(0xF3F4FA), 0), (RGB(0xE4E7F2), 1)], sheen: 0.5, rimSpec: 0.9, rimShade: 0.12,
                        meshBehind: true,
                        tube: (white.alpha(0.98), RGB(0xEEF0F6, 0.92), RGB(0xB4BCCC, 0.9)), tubeLine: RGB(0x0F1529, 0.14),
                        milk: RGB(0xF4F6FA), milkAlpha: 0.2, shade: RGB(0x0D1426), shadeAlpha: 0.14,
                        castShadow: RGB(0x101530, 0.22),
                        upper: (white, indigoDeep.mix(white, 0.1)), lower: (white, tealDeep.mix(white, 0.1)), caustic: 0.3)
        }
    }
}

// MARK: - Rendering

struct Renderer {
    let look: Look
    let mark: Mark
    let px: Int
    let small: Bool
    /// Canvas units per grid unit, and where grid (24, 24) lands.
    var k: CGFloat { small ? 16 : 13.6 }
    var origin: CGPoint { CGPoint(x: 512 - 24 * k + (small ? 0 : 6), y: 512 - 24 * k) }
    var toCanvas: CGAffineTransform { CGAffineTransform(translationX: origin.x, y: origin.y).scaledBy(x: k, y: k) }

    func path(_ p: CGPath, dx: CGFloat = 0, dy: CGFloat = 0) -> CGPath {
        var t = toCanvas.translatedBy(x: dx, y: dy)
        return p.copy(using: &t)!
    }
    func gx(_ x: CGFloat) -> CGFloat { origin.x + x * k }
    func gy(_ y: CGFloat) -> CGFloat { origin.y + y * k }

    func render() -> CGImage {
        let c = makeContext(px)
        let tile = squircle(tileRect, tileRadius)

        // 1. macOS drop shadow: a tight contact shadow plus a soft ambient one.
        if !small {
            let s1 = layer(px) { l in l.addPath(squircle(tileRect.offsetBy(dx: 0, dy: 10), tileRadius)); l.setFillColor(RGB(0, 0.30).cg); l.fillPath() }
            put(blur(s1, 9), in: c)
            let s2 = layer(px) { l in l.addPath(squircle(tileRect.insetBy(dx: 18, dy: 18).offsetBy(dx: 0, dy: 26), tileRadius)); l.setFillColor(RGB(0, 0.22).cg); l.fillPath() }
            put(blur(s2, 26), in: c)
        } else {
            let s1 = layer(px) { l in l.addPath(squircle(tileRect.offsetBy(dx: 0, dy: 16), tileRadius)); l.setFillColor(RGB(0, 0.28).cg); l.fillPath() }
            put(blur(s1, 14), in: c)
        }

        // 2. Tile body.
        c.saveGState(); c.addPath(tile); c.clip()
        linear(c, look.tileStops, from: CGPoint(x: tileRect.minX, y: tileRect.minY), to: CGPoint(x: tileRect.maxX, y: tileRect.maxY))
        if look.meshBehind {
            // The onboarding mesh: the two destination accents seen through thick frost.
            let m = layer(px) { l in
                radial(l, [(indigo.alpha(0.85), 0), (indigo.alpha(0), 1)], at: CGPoint(x: 800, y: 250), radius: 520)
                radial(l, [(teal.alpha(0.85), 0), (teal.alpha(0), 1)], at: CGPoint(x: 800, y: 800), radius: 520)
                radial(l, [(RGB(0xA5B4FC, 0.5), 0), (RGB(0xA5B4FC, 0), 1)], at: CGPoint(x: 260, y: 300), radius: 380)
            }
            put(blur(m, 40), in: c)
            c.setFillColor(white.alpha(0.18).cg); c.fill(tileRect)
        }
        radial(c, [(white.alpha(look.sheen * 0.55), 0), (white.alpha(0), 1)], at: CGPoint(x: 240, y: 200), radius: 620)
        c.restoreGState()

        // 3. The mark sits on the tile: cast shadow, then tinted caustics, then the glass.
        let parts: [(CGPath, CGFloat, (RGB, RGB)?)] = [(mark.lower, mark.pathWidth, look.lower), (mark.upper, mark.pathWidth, look.upper), (mark.wave, mark.waveWidth, nil)]
        c.saveGState(); c.addPath(tile); c.clip()
        if small { c.restoreGState(); for (p, w, tint) in parts { flatTube(c, p, width: w, tint: tint) }; edge(c, tile); return c.makeImage()! }
        let union = outline(parts)
        let shadow = layer(px) { l in
            var t = CGAffineTransform(translationX: 0.35 * k, y: 1.2 * k)
            l.addPath(union.copy(using: &t)!); l.setFillColor(look.castShadow.cg); l.fillPath()
        }
        put(blur(shadow, 0.8 * k), in: c)
        if look.caustic > 0 {
            let caustic = layer(px) { l in
                for (p, w, tint) in parts {
                    guard let tint else { continue }
                    strokeGradient(l, path(p, dx: 0.8, dy: 2.6), width: w * k * 0.5,
                                   [(tint.1.alpha(0), 0), (tint.1.alpha(look.caustic), 1)], from: CGPoint(x: gx(24), y: 0), to: CGPoint(x: gx(44), y: 0))
                }
            }
            put(blur(caustic, 0.7 * k), in: c)
        }
        c.restoreGState()

        glass(c, parts, union)
        edge(c, tile)
        return c.makeImage()!
    }

    func edge(_ c: CGContext, _ tile: CGPath) {
        // 4. Tile edge light: one top-left source, spec on the upper-left rim, shade lower-right.
        c.saveGState(); c.addPath(tile); c.clip()
        let rim = small ? 16.0 : 7.0
        strokeGradient(c, tile, width: rim * 2, [(white.alpha(0.95 * look.rimSpec), 0), (white.alpha(0), 0.38), (white.alpha(0), 0.75), (white.alpha(0.16 * look.rimSpec), 1)],
                       from: CGPoint(x: tileRect.minX, y: tileRect.minY), to: CGPoint(x: tileRect.maxX, y: tileRect.maxY))
        strokeGradient(c, tile, width: 26, [(RGB(0, 0), 0.6), (RGB(0x0A0F24, look.rimShade), 1)],
                       from: CGPoint(x: 0, y: tileRect.minY), to: CGPoint(x: 0, y: tileRect.maxY))
        c.restoreGState()
        stroke(c, tile, width: small ? 6 : 2, look.tubeLine.alpha(look.tubeLine.a * 0.8))
    }

    /// 16/32 px: solid, high-contrast glass — milk-white wave, saturated paths, one light edge.
    func flatTube(_ c: CGContext, _ grid: CGPath, width w: CGFloat, tint: (RGB, RGB)?) {
        let p = path(grid)
        let box = p.boundingBox.insetBy(dx: 0, dy: -w * k / 2)
        strokeGradient(c, p, width: w * k, [(white, 0), (RGB(0xDDE1EC), 1)], from: CGPoint(x: 0, y: box.minY), to: CGPoint(x: 0, y: box.maxY))
        if let tint {
            strokeGradient(c, p, width: w * k, [(tint.0.alpha(0), 0), (tint.0, 0.25), (tint.1, 0.6), (tint.1, 1)],
                           from: CGPoint(x: gx(23.5), y: 0), to: CGPoint(x: gx(42), y: 0))
        }
    }

    /// The mark's three strokes as one seamless outline, so the fork has no internal seams.
    func outline(_ parts: [(CGPath, CGFloat, (RGB, RGB)?)]) -> CGPath {
        parts.map { path($0.0).copy(strokingWithWidth: $0.1 * k, lineCap: .round, lineJoin: .round, miterLimit: 10) }
            .reduce(CGMutablePath() as CGPath) { $0.union($1) }
    }

    /// The edge of `u` that faces away from (dx, dy): a soft inner rim, clipped to `u`.
    func rim(_ c: CGContext, _ u: CGPath, dx: CGFloat, dy: CGFloat, softness: CGFloat, _ color: RGB) {
        let img = layer(px) { l in
            l.addPath(u); l.setFillColor(white.cg); l.fillPath()
            var t = CGAffineTransform(translationX: dx, y: dy)
            l.setBlendMode(.destinationOut); l.addPath(u.copy(using: &t)!); l.fillPath()
        }
        let tinted = layer(px) { l in
            put(blur(img, softness), in: l)
            l.setBlendMode(.sourceIn); l.setFillColor(color.cg); l.fill(CGRect(x: 0, y: 0, width: canvas, height: canvas))
        }
        c.saveGState(); c.addPath(u); c.clip(); put(tinted, in: c); c.restoreGState()
    }

    /// Frosted-glass tubes, one light top-left (GlassStageRenderer's .base/.tint/.milk/.top, drawn
    /// across the whole union so the fork is one piece of glass).
    func glass(_ c: CGContext, _ parts: [(CGPath, CGFloat, (RGB, RGB)?)], _ u: CGPath) {
        let box = u.boundingBox
        c.saveGState(); c.addPath(u); c.setStrokeColor(look.tubeLine.cg); c.setLineWidth(0.25 * k); c.strokePath(); c.restoreGState()
        c.saveGState(); c.addPath(u); c.clip()
        linear(c, [(look.tube.0, 0), (look.tube.1, 0.55), (look.tube.2, 1)], from: CGPoint(x: 0, y: box.minY), to: CGPoint(x: 0, y: box.maxY))
        for (p, w, tint) in parts {
            guard let tint else { continue }
            // Backlight rises along the path: the sound takes on its destination's colour.
            strokeGradient(c, path(p), width: w * k + 2, [(tint.0.alpha(0), 0), (tint.0.alpha(0.8), 0.2), (tint.1, 0.7), (tint.1, 1)],
                           from: CGPoint(x: gx(23.6), y: 0), to: CGPoint(x: gx(44), y: 0))
        }
        c.setFillColor(look.milk.alpha(look.milkAlpha).cg); c.fill(box)
        c.restoreGState()
        // Thickness: shade gathers on the lower-right inside edge, light on the upper-left one,
        // and a little light refracted through the glass exits at the lower edge.
        rim(c, u, dx: -0.9 * k, dy: -1.1 * k, softness: 0.7 * k, look.shade.alpha(look.shadeAlpha * 2.2))
        rim(c, u, dx: 0.8 * k, dy: 1.0 * k, softness: 0.5 * k, white.alpha(0.55))
        rim(c, u, dx: -0.25 * k, dy: -0.3 * k, softness: 0.12 * k, white.alpha(0.35))
        // Specular streak along each tube's upper edge.
        let spec = layer(px) { l in
            for (p, w, _) in parts { stroke(l, path(p, dx: -0.12, dy: -w * 0.2), width: w * 0.16 * k, white.alpha(0.9)) }
        }
        c.saveGState(); c.addPath(u); c.clip(); put(blur(spec, 0.14 * k), in: c); c.restoreGState()
    }
}

func render(_ d: Direction, px: Int, small: Bool = false) -> CGImage {
    Renderer(look: .of(d), mark: small ? .small : .full, px: px, small: small).render()
}

/// 16 and 32 px are drawn directly at their pixel size so the pixel-aligned destinations stay crisp.
func renderSmall(_ d: Direction, px: Int) -> CGImage {
    render(d, px: px, small: true)
}
func writePNG(_ img: CGImage, _ url: URL) {
    let rep = NSBitmapImageRep(cgImage: img)
    try! FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try! rep.representation(using: .png, properties: [:])!.write(to: url)
}

// MARK: - Preview sheet

func text(_ s: String, in c: CGContext, at p: CGPoint, size: CGFloat, color: NSColor, weight: NSFont.Weight = .regular) {
    let ns = NSGraphicsContext(cgContext: c, flipped: true)
    NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = ns
    (s as NSString).draw(at: p, withAttributes: [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color])
    NSGraphicsContext.restoreGraphicsState()
}

func drawImage(_ img: CGImage, in c: CGContext, rect: CGRect) {
    c.saveGState()
    c.translateBy(x: rect.minX, y: rect.maxY); c.scaleBy(x: 1, y: -1)
    c.interpolationQuality = .none
    c.draw(img, in: CGRect(origin: .zero, size: rect.size))
    c.restoreGState()
}

func previewSheet(_ icons: [Int: CGImage]) -> CGImage {
    let W = 2000, H = 1500
    let c = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: 0, space: sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.translateBy(x: 0, y: CGFloat(H)); c.scaleBy(x: 1, y: -1)
    for (i, dark) in [false, true].enumerated() {
        let y0 = CGFloat(i * H / 2)
        let panel = CGRect(x: 0, y: y0, width: CGFloat(W), height: CGFloat(H / 2))
        c.saveGState(); c.clip(to: panel)
        linear(c, dark ? [(RGB(0x1B1F3A), 0), (RGB(0x0E1020), 1)] : [(RGB(0xDDE6F3), 0), (RGB(0xF2EEE9), 1)],
               from: panel.origin, to: CGPoint(x: panel.maxX, y: panel.maxY))
        let ink: NSColor = dark ? NSColor(white: 1, alpha: 0.85) : NSColor(white: 0, alpha: 0.75)
        let faint: NSColor = dark ? NSColor(white: 1, alpha: 0.5) : NSColor(white: 0, alpha: 0.45)
        text(dark ? "Dark desktop" : "Light desktop", in: c, at: CGPoint(x: 48, y: y0 + 32), size: 22, color: ink, weight: .semibold)

        // Sizes at 1× pixels.
        var x: CGFloat = 48
        let base = y0 + 90 + 512
        for s in [512, 256, 128, 64, 32, 16] {
            let img = icons[s]!
            drawImage(img, in: c, rect: CGRect(x: x, y: base - CGFloat(s), width: CGFloat(s), height: CGFloat(s)))
            text("\(s)", in: c, at: CGPoint(x: x + CGFloat(s) / 2 - 10, y: base + 10), size: 15, color: faint)
            x += CGFloat(s) + 36
        }

        // Mock Dock.
        let dockX: CGFloat = 1240, dockY = y0 + 470, cell: CGFloat = 112
        let dock = CGRect(x: dockX, y: dockY, width: 5 * (cell + 14) + 18, height: cell + 28)
        c.addPath(squircle(dock, 30)); c.setFillColor((dark ? RGB(0x3A3F5C, 0.55) : RGB(0xFFFFFF, 0.5)).cg); c.fillPath()
        c.addPath(squircle(dock, 30)); c.setStrokeColor((dark ? white.alpha(0.18) : white.alpha(0.8)).cg); c.setLineWidth(1.5); c.strokePath()
        let neighbours: [RGB] = [RGB(0x5AC8FA), RGB(0xAEB4C2), RGB(0x34C759), RGB(0xFF9F0A)]
        for j in 0..<5 {
            let r = CGRect(x: dockX + 16 + CGFloat(j) * (cell + 14), y: dockY + 14, width: cell, height: cell)
            if j == 2 {
                drawImage(icons[256]!, in: c, rect: r)   // 112 pt @2x-ish
                c.setFillColor((dark ? white.alpha(0.8) : RGB(0, 0.6)).cg)
                c.fillEllipse(in: CGRect(x: r.midX - 3, y: dock.maxY - 9, width: 6, height: 6))
            } else {
                let inner = CGRect(x: r.minX + cell * 100 / 1024, y: r.minY + cell * 100 / 1024, width: cell * 824 / 1024, height: cell * 824 / 1024)
                c.addPath(squircle(inner, inner.width * 0.225))
                c.setFillColor(neighbours[j > 2 ? j - 1 : j].alpha(dark ? 0.5 : 0.55).cg); c.fillPath()
            }
        }
        text("Dock", in: c, at: CGPoint(x: dockX, y: dockY - 34), size: 15, color: faint)

        // Mock Finder list rows (16 pt icon at 2× and 1×).
        let fx: CGFloat = 1240, fy = y0 + 140
        let list = CGRect(x: fx, y: fy, width: 700, height: 200)
        c.addPath(squircle(list, 14)); c.setFillColor((dark ? RGB(0x23263D) : RGB(0xFFFFFF)).cg); c.fillPath()
        text("Finder", in: c, at: CGPoint(x: fx, y: fy - 34), size: 15, color: faint)
        let rows: [(String, String, Bool, CGImage?)] = [("Safari", "Application", false, nil), ("SoundSplit", "Application", true, icons[32]!), ("SoundSplit (1×)", "Application", false, icons[16]!), ("System Settings", "Application", false, nil)]
        for (j, row) in rows.enumerated() {
            let ry = fy + 12 + CGFloat(j) * 44
            if row.2 {
                c.addPath(squircle(CGRect(x: fx + 8, y: ry, width: 684, height: 40), 8))
                c.setFillColor(RGB(0x0A64D6, dark ? 0.75 : 0.9).cg); c.fillPath()
            }
            let iconRect = CGRect(x: fx + 22, y: ry + 4, width: 32, height: 32)
            if let img = row.3 {
                if img.width == 16 {
                    drawImage(img, in: c, rect: CGRect(x: iconRect.minX + 8, y: iconRect.minY + 8, width: 16, height: 16))
                } else { drawImage(img, in: c, rect: iconRect) }
            } else {
                c.addPath(squircle(iconRect.insetBy(dx: 3, dy: 3), 6)); c.setFillColor(RGB(0x8E8E93, 0.45).cg); c.fillPath()
            }
            let col: NSColor = row.2 ? .white : ink
            text(row.0, in: c, at: CGPoint(x: fx + 68, y: ry + 9), size: 16, color: col)
            text(row.1, in: c, at: CGPoint(x: fx + 470, y: ry + 9), size: 16, color: row.2 ? NSColor(white: 1, alpha: 0.85) : faint)
        }
        c.restoreGState()
    }
    return c.makeImage()!
}

/// Review aid: each direction at 256, plus 32 and 16 shown ×8 (nearest) and at 1×, on light and dark.
func zoomSheet() -> CGImage {
    let W = 3 * 560, H = 2 * 560
    let c = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: 0, space: sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.translateBy(x: 0, y: CGFloat(H)); c.scaleBy(x: 1, y: -1)
    for (row, bg) in [RGB(0xECEFF4), RGB(0x1C1E2B)].enumerated() {
        c.setFillColor(bg.cg); c.fill(CGRect(x: 0, y: row * 560, width: W, height: 560))
        for (i, d) in Direction.allCases.enumerated() {
            let x = CGFloat(i * 560), y = CGFloat(row * 560)
            drawImage(render(d, px: 256), in: c, rect: CGRect(x: x + 10, y: y + 10, width: 256, height: 256))
            drawImage(renderSmall(d, px: 32), in: c, rect: CGRect(x: x + 286, y: y + 10, width: 256, height: 256))
            drawImage(renderSmall(d, px: 16), in: c, rect: CGRect(x: x + 10, y: y + 290, width: 256, height: 256))
            drawImage(renderSmall(d, px: 32), in: c, rect: CGRect(x: x + 300, y: y + 300, width: 32, height: 32))
            drawImage(renderSmall(d, px: 16), in: c, rect: CGRect(x: x + 350, y: y + 308, width: 16, height: 16))
            drawImage(render(d, px: 64), in: c, rect: CGRect(x: x + 390, y: y + 290, width: 64, height: 64))
        }
    }
    return c.makeImage()!
}

// MARK: - Main

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let args = Set(CommandLine.arguments.dropFirst())
let chosen = Direction.night

if args.contains("--directions") {
    for d in Direction.allCases {
        writePNG(render(d, px: 256), root.appendingPathComponent("docs/icons/app-icon-directions/\(d.rawValue)-256.png"))
        writePNG(renderSmall(d, px: 16), root.appendingPathComponent("docs/icons/app-icon-directions/\(d.rawValue)-16.png"))
        writePNG(renderSmall(d, px: 32), root.appendingPathComponent("docs/icons/app-icon-directions/\(d.rawValue)-32.png"))
    }
    if let zoomDir = ProcessInfo.processInfo.environment["ZOOM_DIR"] { writePNG(zoomSheet(), URL(fileURLWithPath: zoomDir).appendingPathComponent("zoom.png")) }
    exit(0)
}

let out = root.appendingPathComponent("Resources/AppIcon")
let iconset = out.appendingPathComponent("AppIcon.iconset")
try? FileManager.default.removeItem(at: iconset)
let master = render(chosen, px: 1024)
writePNG(master, out.appendingPathComponent("AppIcon-1024.png"))

var bySize: [Int: CGImage] = [1024: master]
for s in [512, 256, 128, 64] { bySize[s] = render(chosen, px: s) }
for s in [16, 32] { bySize[s] = renderSmall(chosen, px: s) }

let entries: [(String, Int)] = [
    ("icon_16x16", 16), ("icon_16x16@2x", 32), ("icon_32x32", 32), ("icon_32x32@2x", 64),
    ("icon_128x128", 128), ("icon_128x128@2x", 256), ("icon_256x256", 256), ("icon_256x256@2x", 512),
    ("icon_512x512", 512), ("icon_512x512@2x", 1024),
]
for (name, s) in entries { writePNG(bySize[s]!, iconset.appendingPathComponent("\(name).png")) }

let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", iconset.path, "-o", out.appendingPathComponent("AppIcon.icns").path]
try iconutil.run(); iconutil.waitUntilExit()
guard iconutil.terminationStatus == 0 else { fatalError("iconutil failed") }

if args.contains("--preview") {
    writePNG(previewSheet(bySize), root.appendingPathComponent("docs/icons/app-icon-preview.png"))
}
print("Wrote \(out.path)")
