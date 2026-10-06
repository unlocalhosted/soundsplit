import AppKit
import SwiftUI

/// An app's identity colour as two sRGB values, one per appearance, plus where it came from.
/// Both clear 4.5:1 against the worst-case surface of their appearance (see `OKLCH.surfaces`).
struct AppAccentPalette: Hashable, Codable, Sendable {
    enum Origin: String, Codable, Sendable {
        /// The brand colour curated in SoundSourceCatalog.
        case catalog
        /// The dominant chromatic colour of the app's icon.
        case icon
        /// Nothing chromatic to go on (monochrome brand and icon): the system accent.
        case fallback
    }

    let light: UInt32
    let dark: UInt32
    let origin: Origin

    /// One `AppAccent` per palette, kept: a `Color` over a dynamic `NSColor` is equal only to itself,
    /// so a fresh one per read would make every row compare unequal and rebuild on each render.
    @MainActor var accent: AppAccent {
        if origin == .fallback { return .fallback }
        if let kept = Self.accents[self] { return kept }
        let made = AppAccent(color: Color(nsColor: Self.dynamic(light: light, dark: dark)))
        Self.accents[self] = made
        return made
    }

    @MainActor private static var accents: [AppAccentPalette: AppAccent] = [:]

    static func dynamic(light: UInt32, dark: UInt32) -> NSColor {
        NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return OKLCH.nsColor(isDark ? dark : light)
        }
    }

    /// Light and dark variants of one brand colour, clamped to the accent lightness bands.
    static func derive(from rgb: UInt32, origin: Origin) -> AppAccentPalette {
        let colour = OKLCH(rgb: rgb)
        return AppAccentPalette(light: colour.accentVariant(dark: false).rgb,
                                dark: colour.accentVariant(dark: true).rgb, origin: origin)
    }
}

extension AppAccent {
    /// The app's identity colour, light/dark aware. Catalog brand colour first (including a
    /// web app's brand, e.g. a YouTube Music shim is YouTube red); otherwise the dominant
    /// icon colour; otherwise `.fallback`. Cached per bundle ID + app version.
    @MainActor static func resolve(bundleID: String, url: URL?) -> AppAccent {
        AppAccentResolver.palette(bundleID: bundleID, url: url).accent
    }
}

extension AppAudioRow {
    /// The row's identity colour (level bar, path gradient). Memoised; cheap to read per frame.
    @MainActor var accent: AppAccent { AppAccent.resolve(bundleID: bundleID, url: url) }

    /// The row's real app icon, cached and placeholder-safe (see `SourceIcon`).
    @MainActor var sourceIcon: NSImage { SourceIcon.image(bundleID: bundleID, url: url, name: name) }

    /// Non-nil when the row is an installed web app (PWA / Safari web app).
    var webApp: WebAppIdentity? { WebAppIdentity.identify(bundleID: bundleID, url: url) }
}

@MainActor
enum AppAccentResolver {
    /// Bump when the extraction or clamping changes, to invalidate cached palettes.
    static let algorithmVersion = 1

    private static var memory: [String: AppAccentPalette] = [:]
    private static var disk: [String: AppAccentPalette]?
    /// Per (bundle ID, URL) answer: rows read their accent on every render of the list, and both the
    /// curated path (OKLCH contrast loops) and the bundle path (`locate`) are far more than a lookup.
    private static var byApp: [String: AppAccentPalette] = [:]

    static func palette(bundleID: String, url: URL?) -> AppAccentPalette {
        let appKey = bundleID + "\u{0}" + (url?.path ?? "")
        if let hit = byApp[appKey] { return hit }
        let palette = derivePalette(bundleID: bundleID, url: url)
        // A fallback from a placeholder icon may become a real colour once the app is installed.
        if palette.origin != .fallback { byApp[appKey] = palette }
        return palette
    }

    private static func derivePalette(bundleID: String, url: URL?) -> AppAccentPalette {
        // Curated brands need no bundle on disk and no cache.
        if let curated = curated(bundleID: bundleID, url: url) { return curated }

        let bundle = SourceAppBundle.locate(bundleID: bundleID, url: url)
        let key = "\(bundle.cacheKey)#\(algorithmVersion)"
        if let hit = memory[key] { return hit }
        if let hit = loadDisk()[key] { memory[key] = hit; return hit }
        // Uninstalled or moved: reuse the last palette stored for any version of it.
        if bundle.url == nil, let hit = loadDisk().first(where: { $0.key.hasPrefix(bundleID + "@") })?.value {
            memory[key] = hit
            return hit
        }

        let (icon, origin) = SourceIcon.resolve(bundleID: bundleID, url: bundle.url, name: bundleID)
        let palette: AppAccentPalette
        if origin != .placeholder, let dominant = IconColourExtractor.dominantColour(of: icon) {
            palette = .derive(from: dominant, origin: .icon)
        } else {
            palette = AppAccentPalette(light: 0, dark: 0, origin: .fallback)
        }
        memory[key] = palette
        // Only persist what came from a real bundle; a placeholder may become an icon later.
        if origin == .live { saveDisk(key, palette) }
        return palette
    }

    private static func curated(bundleID: String, url: URL?) -> AppAccentPalette? {
        let source = SoundSourceCatalog.source(forBundleID: bundleID)
            ?? WebAppIdentity.identify(bundleID: bundleID, url: url)?.catalogSource
        guard let source, let brand = source.brand else { return nil }
        // Hand-tuned overrides still pass through the contrast clamp (a no-op when already compliant).
        let light = OKLCH(rgb: source.light ?? brand).accentVariant(dark: false).rgb
        let dark = OKLCH(rgb: source.dark ?? brand).accentVariant(dark: true).rgb
        return AppAccentPalette(light: light, dark: dark, origin: .catalog)
    }

    // MARK: - Disk cache

    private static func loadDisk() -> [String: AppAccentPalette] {
        if let disk { return disk }
        let loaded = (try? Data(contentsOf: SourceIdentityCache.accentsFile))
            .flatMap { try? JSONDecoder().decode([String: AppAccentPalette].self, from: $0) } ?? [:]
        disk = loaded
        return loaded
    }

    private static func saveDisk(_ key: String, _ palette: AppAccentPalette) {
        var all = loadDisk()
        // Drop older versions of the same app so the file doesn't grow on every update.
        let prefix = key.prefix { $0 != "@" } + "@"
        all = all.filter { !$0.key.hasPrefix(prefix) }
        all[key] = palette
        disk = all
        guard let data = try? JSONEncoder().encode(all) else { return }
        let file = SourceIdentityCache.accentsFile
        Task.detached(priority: .utility) {
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: file, options: .atomic)
        }
    }
}

// MARK: - Icon colour extraction

enum IconColourExtractor {
    static let sampleSize = 32
    static let hueBins = 24

    /// The dominant chromatic colour of an icon, sRGB, or nil when the icon is
    /// essentially monochrome. Downsamples to 32×32, ignores transparent, near-white,
    /// near-black and grey pixels, and builds a hue histogram weighted by chroma
    /// ² (saturation) × alpha. The winning hue (smoothed with its neighbours) is averaged
    /// in OKLab over the pixels in that hue band.
    @MainActor static func dominantColour(of image: NSImage) -> UInt32? {
        guard let rep = SourceIcon.bitmap(image, pixels: sampleSize), let data = rep.bitmapData else { return nil }
        let bytesPerRow = rep.bytesPerRow
        var samples: [(lab: OKLab, weight: Double, bin: Int)] = []
        var opaque = 0
        for y in 0..<sampleSize {
            for x in 0..<sampleSize {
                let p = data + y * bytesPerRow + x * 4
                let alpha = Double(p[3]) / 255
                guard alpha >= 0.5 else { continue }
                opaque += 1
                // Un-premultiply.
                let r = Double(p[0]) / 255 / alpha, g = Double(p[1]) / 255 / alpha, b = Double(p[2]) / 255 / alpha
                let lab = OKLab(r: min(1, r), g: min(1, g), b: min(1, b))
                let chroma = lab.chroma
                guard lab.l > 0.2, lab.l < 0.93, chroma > 0.05 else { continue }
                let hue = lab.hue
                let bin = Int(hue / 360 * Double(hueBins)) % hueBins
                // Squared chroma: vivid pixels dominate glossy, tinted shading.
                samples.append((lab, chroma * chroma * alpha, bin))
            }
        }
        // At least 6 % of the icon must be chromatic, else it's a monochrome icon.
        guard opaque > 0, Double(samples.count) / Double(opaque) >= 0.06 else { return nil }

        var histogram = [Double](repeating: 0, count: hueBins)
        for sample in samples { histogram[sample.bin] += sample.weight }
        let smoothed = (0..<hueBins).map { i in
            histogram[i] + 0.5 * histogram[(i + hueBins - 1) % hueBins] + 0.5 * histogram[(i + 1) % hueBins]
        }
        guard let winner = smoothed.indices.max(by: { smoothed[$0] < smoothed[$1] }) else { return nil }
        let band: Set<Int> = [(winner + hueBins - 1) % hueBins, winner, (winner + 1) % hueBins]

        var (l, a, b, total) = (0.0, 0.0, 0.0, 0.0)
        for sample in samples where band.contains(sample.bin) {
            l += sample.lab.l * sample.weight
            a += sample.lab.a * sample.weight
            b += sample.lab.b * sample.weight
            total += sample.weight
        }
        guard total > 0 else { return nil }
        // Averaging a hue band desaturates a little; never go below a recognisable chroma.
        var mean = OKLCH(l: l / total, c: hypot(a, b) / total, h: OKLab(l: 0, a: a, b: b).hue)
        mean.c = max(mean.c, 0.08)
        return mean.gamutMapped().rgb
    }
}

// MARK: - OKLab / OKLCH

struct OKLab {
    var l: Double, a: Double, b: Double

    init(l: Double, a: Double, b: Double) { self.l = l; self.a = a; self.b = b }

    /// From gamma-encoded sRGB 0…1.
    init(r: Double, g: Double, b: Double) {
        let (lr, lg, lb) = (OKLab.linear(r), OKLab.linear(g), OKLab.linear(b))
        let lc = cbrt(0.4122214708 * lr + 0.5363325363 * lg + 0.0514459929 * lb)
        let mc = cbrt(0.2119034982 * lr + 0.6806995451 * lg + 0.1073969566 * lb)
        let sc = cbrt(0.0883024619 * lr + 0.2817188376 * lg + 0.6299787005 * lb)
        l = 0.2104542553 * lc + 0.7936177850 * mc - 0.0040720468 * sc
        a = 1.9779984951 * lc - 2.4285922050 * mc + 0.4505937099 * sc
        self.b = 0.0259040371 * lc + 0.7827717662 * mc - 0.8086757660 * sc
    }

    var chroma: Double { hypot(a, b) }
    var hue: Double { let h = atan2(b, a) * 180 / .pi; return h < 0 ? h + 360 : h }

    /// Linear sRGB, possibly out of 0…1 when out of gamut.
    var linearRGB: (Double, Double, Double) {
        let lc = l + 0.3963377774 * a + 0.2158037573 * b
        let mc = l - 0.1055613458 * a - 0.0638541728 * b
        let sc = l - 0.0894841775 * a - 1.2914855480 * b
        let (lr, mr, sr) = (lc * lc * lc, mc * mc * mc, sc * sc * sc)
        return (4.0767416621 * lr - 3.3077115913 * mr + 0.2309699292 * sr,
                -1.2684380046 * lr + 2.6097574011 * mr - 0.3413193965 * sr,
                -0.0041960863 * lr - 0.7034186147 * mr + 1.7076147010 * sr)
    }

    static func linear(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
    static func gamma(_ c: Double) -> Double { c <= 0.0031308 ? 12.92 * c : 1.055 * pow(c, 1 / 2.4) - 0.055 }
}

struct OKLCH {
    var l: Double, c: Double, h: Double

    /// Accent lightness bands (VISUAL_LANGUAGE §4 / AppAccent): light 45–65, dark 55–75.
    static let lightBand = 0.45...0.65
    static let darkBand = 0.55...0.75
    /// Worst-case surfaces the accent sits on: the lightest light surface (white) and the
    /// lightest dark surface (popover material over a dark desktop, ≈ #323232).
    static let surfaces = (light: UInt32(0xFFFFFF), dark: UInt32(0x323232))
    static let minimumContrast = 4.5

    init(l: Double, c: Double, h: Double) { self.l = l; self.c = c; self.h = h }

    init(rgb: UInt32) {
        let lab = OKLab(r: Double((rgb >> 16) & 0xFF) / 255, g: Double((rgb >> 8) & 0xFF) / 255, b: Double(rgb & 0xFF) / 255)
        self.init(l: lab.l, c: lab.chroma, h: lab.hue)
    }

    var lab: OKLab { OKLab(l: l, a: c * cos(h * .pi / 180), b: c * sin(h * .pi / 180)) }

    var inGamut: Bool {
        let (r, g, b) = lab.linearRGB
        let e = 1e-4
        return (-e...1 + e).contains(r) && (-e...1 + e).contains(g) && (-e...1 + e).contains(b)
    }

    /// Same lightness and hue, chroma reduced until it fits sRGB.
    func gamutMapped() -> OKLCH {
        if inGamut { return self }
        var (low, high) = (0.0, c)
        for _ in 0..<24 {
            let mid = (low + high) / 2
            if OKLCH(l: l, c: mid, h: h).inGamut { low = mid } else { high = mid }
        }
        return OKLCH(l: l, c: low, h: h)
    }

    var rgb: UInt32 {
        let (r, g, b) = lab.linearRGB
        func byte(_ v: Double) -> UInt32 { UInt32((OKLab.gamma(min(1, max(0, v))) * 255).rounded()) }
        return byte(r) << 16 | byte(g) << 8 | byte(b)
    }

    /// The accent for one appearance: lightness clamped into its band, then moved
    /// (darker for light, lighter for dark) until it clears 4.5:1 on the worst-case
    /// surface. Hue is always kept; chroma only drops where sRGB can't hold it.
    func accentVariant(dark: Bool) -> OKLCH {
        let band = dark ? Self.darkBand : Self.lightBand
        var colour = OKLCH(l: min(band.upperBound, max(band.lowerBound, l)), c: c, h: h).gamutMapped()
        let surface = dark ? Self.surfaces.dark : Self.surfaces.light
        let step = dark ? 0.005 : -0.005
        while Self.contrast(colour.rgb, surface) < Self.minimumContrast, (0.25...0.95).contains(colour.l + step) {
            colour = OKLCH(l: colour.l + step, c: c, h: h).gamutMapped()
        }
        return colour
    }

    static func relativeLuminance(_ rgb: UInt32) -> Double {
        let r = OKLab.linear(Double((rgb >> 16) & 0xFF) / 255)
        let g = OKLab.linear(Double((rgb >> 8) & 0xFF) / 255)
        let b = OKLab.linear(Double(rgb & 0xFF) / 255)
        return 0.2126 * r + 0.7152 * g + 0.0722 * b
    }

    static func contrast(_ x: UInt32, _ y: UInt32) -> Double {
        let (a, b) = (relativeLuminance(x), relativeLuminance(y))
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    static func nsColor(_ rgb: UInt32) -> NSColor {
        NSColor(srgbRed: CGFloat((rgb >> 16) & 0xFF) / 255, green: CGFloat((rgb >> 8) & 0xFF) / 255,
                blue: CGFloat(rgb & 0xFF) / 255, alpha: 1)
    }
}
