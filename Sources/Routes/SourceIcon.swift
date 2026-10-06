import AppKit

/// Where a source app lives on disk and which build it is. Shared by the icon and
/// accent resolvers so both cache per bundle ID + version.
struct SourceAppBundle: Sendable {
    let bundleID: String
    /// The outermost `.app`, so a helper's path never stands in for its parent.
    let url: URL?
    /// "<short version> (<build>)", or "" when unknown. Changes on app update.
    let version: String

    var cacheKey: String { "\(bundleID)@\(version)" }

    static func locate(bundleID: String, url: URL?) -> SourceAppBundle {
        let resolved = (url.map(outermostApp) ?? nil)
            ?? NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first?.bundleURL
            ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
        let info = resolved.flatMap { Bundle(url: $0)?.infoDictionary } ?? [:]
        let short = info["CFBundleShortVersionString"] as? String ?? ""
        let build = info["CFBundleVersion"] as? String ?? ""
        let version = resolved == nil ? "" : "\(short) (\(build))"
        return SourceAppBundle(bundleID: bundleID, url: resolved, version: version)
    }

    /// `/A.app/Contents/Frameworks/B.app` → `/A.app`, matching AudioBridge's ownership rule.
    private static func outermostApp(_ url: URL) -> URL? {
        let path = url.resolvingSymlinksInPath().path
        guard let range = path.range(of: ".app/") else {
            return FileManager.default.fileExists(atPath: path) ? URL(fileURLWithPath: path) : nil
        }
        return URL(fileURLWithPath: String(path[..<range.lowerBound]) + ".app")
    }
}

/// Persistent identity cache: ~/Library/Application Support/SplitSound/SourceIdentity/.
/// Survives an app being quit or uninstalled, so rows keep their real icon and colour.
enum SourceIdentityCache {
    /// Overridable for harnesses; the app uses the default.
    nonisolated(unsafe) static var root: URL = FileManager.default
        .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("SplitSound/SourceIdentity", isDirectory: true)

    static var iconDirectory: URL { root.appendingPathComponent("Icons", isDirectory: true) }
    static var accentsFile: URL { root.appendingPathComponent("accents.json") }

    static func iconFile(bundleID: String) -> URL {
        let safe = bundleID.map { $0.isLetter || $0.isNumber || $0 == "." || $0 == "-" ? $0 : "_" }
        return iconDirectory.appendingPathComponent(String(safe) + ".tiff")
    }

    static func iconVersionFile(bundleID: String) -> URL {
        iconFile(bundleID: bundleID).deletingPathExtension().appendingPathExtension("version")
    }
}

/// The icon every row shows for its app (VISUAL_LANGUAGE §3: the source is always its
/// real icon). Resolution order:
/// 1. A Chromium/Safari web app's own icon (its shim bundle), never the browser's.
/// 2. The running app's icon, else the installed bundle's icon from NSWorkspace.
///    Both are IconServices-backed, multi-representation images that follow the
///    user's macOS 26 icon style (default/dark/clear/tinted) and the current
///    appearance at draw time; AppKit picks the closest representation for the
///    drawn size, so nothing is upscaled.
/// 3. The last-known icon from the disk cache (app quit and uninstalled, or moved).
/// 4. A neutral frosted squircle with the app's initial, drawn at draw time.
///
/// Rows only ever carry the owning app's bundle ID (helpers are attributed to their
/// parent by PlaybackActivityMonitor), and a helper URL is walked up to its outermost
/// `.app`, so a helper's icon never appears.
@MainActor
enum SourceIcon {
    enum Origin: String, Sendable { case live, cached, placeholder }

    /// Representation sizes written to the cache: 16–64 pt at 1× and 2×.
    static let cachedPixelSizes: [Int] = [16, 32, 64, 128]

    private static var memory: [String: (NSImage, Origin)] = [:]
    /// Per (bundle ID, URL) answer, so a row's icon is one dictionary read per body evaluation.
    /// `locate` behind it reads the bundle's Info.plist and asks LaunchServices, too much for a
    /// lookup that every row makes on every render of the list.
    private static var byApp: [String: (NSImage, Origin)] = [:]

    static func image(bundleID: String, url: URL?, name: String) -> NSImage {
        resolve(bundleID: bundleID, url: url, name: name).image
    }

    static func resolve(bundleID: String, url: URL?, name: String) -> (image: NSImage, origin: Origin) {
        let appKey = bundleID + "\u{0}" + (url?.path ?? "")
        if let hit = byApp[appKey] { return hit }
        let result = locateAndResolve(bundleID: bundleID, url: url, name: name)
        if result.origin != .placeholder { byApp[appKey] = result }
        return result
    }

    private static func locateAndResolve(bundleID: String, url: URL?, name: String) -> (image: NSImage, origin: Origin) {
        let bundle = SourceAppBundle.locate(bundleID: bundleID, url: url)
        let key = bundle.cacheKey
        if let hit = memory[key] { return hit }

        let result: (NSImage, Origin)
        if let live = liveIcon(bundle) {
            storeOnDisk(live, bundle: bundle)
            result = (live, .live)
        } else if let cached = cachedIcon(bundleID: bundleID) {
            result = (cached, .cached)
        } else {
            result = (placeholder(name: name), .placeholder)
        }
        // Placeholders aren't memoised: the app may be installed later.
        if result.1 != .placeholder { memory[key] = result }
        return result
    }

    /// Forgets in-memory results (e.g. after the user changes icon style). The disk cache
    /// is version-keyed and refreshes itself on app update.
    static func purgeMemory() {
        memory.removeAll()
        byApp.removeAll()
    }

    /// A CGImage for a given point size and scale, picked from the best representation.
    static func cgImage(_ image: NSImage, points: CGFloat, scale: CGFloat) -> CGImage? {
        var rect = CGRect(x: 0, y: 0, width: points * scale, height: points * scale)
        return image.cgImage(forProposedRect: &rect, context: nil, hints: [.ctm: AffineTransform(scale: 1)])
    }

    // MARK: - Sources

    private static func liveIcon(_ bundle: SourceAppBundle) -> NSImage? {
        // A web app is matched by its own bundle URL, so this is its own icon, not the browser's.
        if WebAppIdentity.identify(bundleID: bundle.bundleID, url: bundle.url) == nil,
           let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundle.bundleID).first,
           let icon = running.icon {
            return icon
        }
        guard let url = bundle.url, FileManager.default.fileExists(atPath: url.path) else { return nil }
        return NSWorkspace.shared.icon(forFile: url.path)
    }

    private static func cachedIcon(bundleID: String) -> NSImage? {
        let file = SourceIdentityCache.iconFile(bundleID: bundleID)
        guard let data = try? Data(contentsOf: file), let image = NSImage(data: data) else { return nil }
        image.size = NSSize(width: 32, height: 32)
        return image
    }

    private static func storeOnDisk(_ image: NSImage, bundle: SourceAppBundle) {
        let versionFile = SourceIdentityCache.iconVersionFile(bundleID: bundle.bundleID)
        if (try? String(contentsOf: versionFile, encoding: .utf8)) == bundle.version { return }
        let reps = cachedPixelSizes.compactMap { bitmap(image, pixels: $0) }
        guard !reps.isEmpty else { return }
        let multi = NSImage(size: NSSize(width: 32, height: 32))
        reps.forEach(multi.addRepresentation)
        guard let tiff = multi.tiffRepresentation(using: .lzw, factor: 0) else { return }
        let version = bundle.version
        let file = SourceIdentityCache.iconFile(bundleID: bundle.bundleID)
        Task.detached(priority: .utility) {
            try? FileManager.default.createDirectory(at: SourceIdentityCache.iconDirectory, withIntermediateDirectories: true)
            try? tiff.write(to: file, options: .atomic)
            try? version.write(to: versionFile, atomically: true, encoding: .utf8)
        }
    }

    /// Renders one exact-pixel representation, letting NSImage choose its source rep.
    static func bitmap(_ image: NSImage, pixels: Int) -> NSBitmapImageRep? {
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.imageInterpolation = .high
        image.draw(in: NSRect(x: 0, y: 0, width: pixels, height: pixels), from: .zero, operation: .copy, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        // Every rep shares one point size so AppKit picks by pixel density.
        let tagged = rep.retagging(with: .sRGB) ?? rep
        tagged.size = NSSize(width: 32, height: 32)
        return tagged
    }

    // MARK: - Placeholder

    /// Neutral frosted squircle with the app's initial. Drawn lazily at the drawn size,
    /// in the current appearance, so it is crisp at every size and right in dark mode.
    static func placeholder(name: String) -> NSImage {
        let initial = name.trimmingCharacters(in: .whitespacesAndNewlines).first.map { String($0).uppercased() } ?? "?"
        return NSImage(size: NSSize(width: 32, height: 32), flipped: false) { rect in
            // macOS app-icon grid: the squircle fills ~80 % of the canvas.
            let inset = rect.width * 0.1
            let body = rect.insetBy(dx: inset, dy: inset)
            let radius = body.width * 0.225
            let shape = NSBezierPath(roundedRect: body, xRadius: radius, yRadius: radius)
            NSColor.labelColor.withAlphaComponent(0.08).setFill()
            shape.fill()
            NSColor.labelColor.withAlphaComponent(0.14).setStroke()
            shape.lineWidth = max(0.5, rect.width / 64)
            shape.stroke()
            let font = NSFont.systemFont(ofSize: body.height * 0.5, weight: .semibold)
            let text = NSAttributedString(string: initial, attributes: [
                .font: font, .foregroundColor: NSColor.secondaryLabelColor,
            ])
            let size = text.size()
            text.draw(at: NSPoint(x: body.midX - size.width / 2, y: body.midY - size.height / 2))
            return true
        }
    }
}
