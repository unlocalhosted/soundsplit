import Foundation

/// An installed web app: a Chromium app shim (Chrome/Edge/Brave/Arc… "Install app") or a
/// Safari web app (macOS 14+ "Add to Dock").
///
/// What Core Audio reports (docs/SOUND_SOURCES.md, "Web apps"):
/// - **Chromium shims** (`com.google.Chrome.app.<id>` etc.) run a tiny `app_mode_loader`
///   process that never opens audio. The web app's sound plays in the *browser's* audio
///   service helper, shared with every tab and every other web app. Core Audio attributes
///   it to the browser; the web app is not separable. Routing must target the browser.
/// - **Safari web apps** (`com.apple.Safari.WebApp.<UUID>`) are their own process hosting
///   WebKit. Audio plays in `com.apple.WebKit.GPU`, whose responsible process is the web
///   app rather than Safari, so responsibility attribution names the web app itself.
struct WebAppIdentity: Equatable, Sendable {
    enum Host: Equatable, Sendable {
        /// A Chromium-family app shim; audio plays in this browser's audio service.
        case chromium(browserBundleID: String)
        /// A Safari web app; audio attributes to the web app itself.
        case safari
    }

    let bundleID: String
    let name: String
    let host: Host
    /// The web app's start URL, when the bundle records it (Chromium shims do).
    let startURL: URL?

    /// The app whose audio actually carries this web app's sound, i.e. what a tap
    /// must target and what Core Audio attributes the sound to.
    var audioOwnerBundleID: String {
        switch host {
        case .chromium(let browser): browser
        case .safari: bundleID
        }
    }

    /// True when Core Audio can tell this web app's sound apart from its browser's.
    var isAudioAttributable: Bool { host == .safari }

    /// The curated source this web app is a front for (music.youtube.com → YouTube Music).
    var catalogSource: SoundSource? {
        SoundSourceCatalog.source(forBundleID: bundleID)
            ?? startURL?.host.flatMap(SoundSourceCatalog.source(forWebHost:))
    }

    static let safariWebAppPrefix = "com.apple.Safari.WebApp."

    /// Identifies a web app from its bundle ID and (optionally) its bundle URL.
    /// Returns nil for ordinary apps. Reads only the bundle's Info.plist.
    static func identify(bundleID: String, url: URL?) -> WebAppIdentity? {
        let info = url.flatMap { Bundle(url: $0)?.infoDictionary } ?? [:]
        let name = (info["CrAppModeShortcutName"] as? String) ?? (info["CFBundleName"] as? String)
            ?? url?.deletingPathExtension().lastPathComponent ?? bundleID
        if bundleID.hasPrefix(safariWebAppPrefix) {
            return WebAppIdentity(bundleID: bundleID, name: name, host: .safari, startURL: nil)
        }
        // Chromium writes the host browser's ID into every shim it creates.
        if let browser = info["CrBundleIdentifier"] as? String {
            let start = (info["CrAppModeShortcutURL"] as? String).flatMap(URL.init(string:))
            return WebAppIdentity(bundleID: bundleID, name: name, host: .chromium(browserBundleID: browser), startURL: start)
        }
        // No bundle at hand: fall back to the "<browser id>.app.<extension id>" naming scheme.
        if let range = bundleID.range(of: ".app."), !bundleID[range.upperBound...].isEmpty {
            let browser = String(bundleID[..<range.lowerBound])
            if SoundSourceCatalog.source(forBundleID: browser)?.hostsAppShims == true {
                return WebAppIdentity(bundleID: bundleID, name: name, host: .chromium(browserBundleID: browser), startURL: nil)
            }
        }
        return nil
    }
}

extension SoundSourceCatalog {
    /// The bundle ID whose processes carry this app's audio. Identity for ordinary apps;
    /// the host browser for Chromium app shims. Use it before creating a route or tap.
    static func audioOwnerBundleID(for bundleID: String, url: URL? = nil) -> String {
        WebAppIdentity.identify(bundleID: bundleID, url: url)?.audioOwnerBundleID ?? bundleID
    }
}
