import Foundation

/// What kind of thing makes the sound. Used for grouping and for sensible defaults,
/// never shown as a label on its own.
enum SoundSourceCategory: String, CaseIterable, Sendable {
    case browser, music, video, call, podcast, creative, game, other
}

/// How an app's audio reaches Core Audio, which decides how SoundSplit finds and taps it.
/// See docs/SOUND_SOURCES.md for the evidence behind each case.
enum SoundSourceAudioPath: String, Sendable {
    /// The app's own process opens the output (AVFoundation, Music, VLC, IINA, mpv-based players).
    case ownProcess
    /// Helper processes inside the app's bundle carry the audio (Chromium's audio
    /// service, Electron/CEF helpers, Firefox content processes). Attributed by
    /// "outermost .app in the executable path" in both PlaybackActivityMonitor and AudioBridge.
    case bundledHelpers
    /// WebKit's GPU process in /System carries the audio (Safari, Orion, DuckDuckGo,
    /// Safari web apps). Attributed only through macOS's responsible-process SPI.
    case webKitGPUProcess
    /// A system daemon carries some or all of the audio (FaceTime calls via avconferenced).
    case systemService
}

/// One curated sound source: a family of bundle IDs that are the same product.
struct SoundSource: Identifiable, Sendable {
    let name: String
    let category: SoundSourceCategory
    /// Every known bundle ID, release channel first. Exact matches.
    let bundleIDs: [String]
    /// Web hosts that identify this source when it runs as a PWA / app shim
    /// (matched against a Chromium shim's `CrAppModeShortcutURL`).
    let webHosts: [String]
    /// Brand colour as published by the brand, sRGB. Nil when the brand is monochrome
    /// or multi-coloured with no dominant hue; the icon extractor decides then.
    let brand: UInt32?
    /// Hand-tuned overrides when the derived light/dark variants misrepresent the brand.
    let light: UInt32?
    let dark: UInt32?
    let audioPath: SoundSourceAudioPath
    /// True when a Chromium-family browser: its PWAs are app shims whose audio plays
    /// in this browser's audio service.
    let hostsAppShims: Bool
    /// Short engineering note: which process carries audio, known limitations.
    let notes: String

    var id: String { bundleIDs.first ?? name }

    init(_ name: String, _ category: SoundSourceCategory, ids: [String], web: [String] = [],
         brand: UInt32?, light: UInt32? = nil, dark: UInt32? = nil,
         audio: SoundSourceAudioPath, shims: Bool = false, notes: String) {
        self.name = name
        self.category = category
        self.bundleIDs = ids
        self.webHosts = web
        self.brand = brand
        self.light = light
        self.dark = dark
        self.audioPath = audio
        self.hostsAppShims = shims
        self.notes = notes
    }
}

/// The curated list of major sound sources on macOS: browsers, music and video
/// players, calls, podcasts, creative tools and games. Lookup is by bundle ID; PWAs
/// resolve through their host browser (see `WebAppIdentity`).
enum SoundSourceCatalog {
    static func source(forBundleID bundleID: String) -> SoundSource? {
        index[bundleID]
    }

    /// The source a web app's start URL belongs to (e.g. music.youtube.com → YouTube Music).
    static func source(forWebHost host: String) -> SoundSource? {
        let host = host.lowercased()
        return all.first { source in
            source.webHosts.contains { host == $0 || host.hasSuffix("." + $0) }
        }
    }

    static func sources(in category: SoundSourceCategory) -> [SoundSource] {
        all.filter { $0.category == category }
    }

    private static let index: [String: SoundSource] = {
        var map: [String: SoundSource] = [:]
        for source in all { for id in source.bundleIDs where map[id] == nil { map[id] = source } }
        return map
    }()

    // Bundle IDs marked "verified" in docs/SOUND_SOURCES.md were read from real bundles
    // on the development Mac; the rest come from vendor documentation and are noted there.
    static let all: [SoundSource] = [
        // MARK: Browsers
        SoundSource("Safari", .browser,
                    ids: ["com.apple.Safari", "com.apple.SafariTechnologyPreview"],
                    brand: 0x0A84FF, audio: .webKitGPUProcess,
                    notes: "Audio plays in com.apple.WebKit.GPU (/System/Library/Frameworks/WebKit.framework/…/XPCServices). Its responsible process is Safari, so attribution needs the responsibility SPI. One GPU process serves every tab: per-tab control is impossible."),
        SoundSource("Google Chrome", .browser,
                    ids: ["com.google.Chrome", "com.google.Chrome.beta", "com.google.Chrome.dev", "com.google.Chrome.canary"],
                    brand: 0x1A73E8, audio: .bundledHelpers, shims: true,
                    notes: "Audio plays in the audio-service utility process \"Google Chrome Helper\" (--utility-sub-type=audio.mojom.AudioService) inside Google Chrome.app/Contents/Frameworks. One process serves all tabs and all installed web apps (com.google.Chrome.app.* shims)."),
        SoundSource("Chromium", .browser, ids: ["org.chromium.Chromium"],
                    brand: 0x4285F4, audio: .bundledHelpers, shims: true,
                    notes: "Same architecture as Chrome; shims are org.chromium.Chromium.app.*."),
        SoundSource("Arc", .browser, ids: ["company.thebrowser.Browser"],
                    brand: 0xFF4F6D, audio: .bundledHelpers, shims: true,
                    notes: "Chromium-based: \"Browser Helper\" audio service inside Arc.app."),
        SoundSource("Dia", .browser, ids: ["company.thebrowser.dia"],
                    brand: nil, audio: .bundledHelpers, shims: true,
                    notes: "Chromium-based (The Browser Company). Audio service helper inside Dia.app."),
        SoundSource("Firefox", .browser,
                    ids: ["org.mozilla.firefox", "org.mozilla.firefoxdeveloperedition", "org.mozilla.nightly"],
                    brand: 0xFF7139, audio: .bundledHelpers,
                    notes: "Audio is opened by content processes (plugin-container.app / \"Firefox Web Content\") nested inside Firefox.app; outermost-.app attribution handles them. Several content processes may play at once (one per site group)."),
        SoundSource("Zen", .browser, ids: ["app.zen-browser.zen"],
                    brand: nil, audio: .bundledHelpers,
                    notes: "Firefox-based; same content-process audio as Firefox."),
        SoundSource("Microsoft Edge", .browser,
                    ids: ["com.microsoft.edgemac", "com.microsoft.edgemac.Beta", "com.microsoft.edgemac.Dev", "com.microsoft.edgemac.Canary"],
                    brand: 0x0078D4, audio: .bundledHelpers, shims: true,
                    notes: "Chromium-based: \"Microsoft Edge Helper\" audio service. PWAs are com.microsoft.edgemac.app.* shims."),
        SoundSource("Brave", .browser,
                    ids: ["com.brave.Browser", "com.brave.Browser.beta", "com.brave.Browser.nightly"],
                    brand: 0xFB542B, audio: .bundledHelpers, shims: true,
                    notes: "Chromium-based: \"Brave Browser Helper\" audio service. PWAs are com.brave.Browser.app.* shims."),
        SoundSource("Opera", .browser,
                    ids: ["com.operasoftware.Opera", "com.operasoftware.OperaGX", "com.operasoftware.OperaAir"],
                    brand: 0xFF1B2D, audio: .bundledHelpers, shims: true,
                    notes: "Chromium-based: \"Opera Helper\" audio service."),
        SoundSource("Vivaldi", .browser, ids: ["com.vivaldi.Vivaldi", "com.vivaldi.Vivaldi.snapshot"],
                    brand: 0xEF3939, audio: .bundledHelpers, shims: true,
                    notes: "Chromium-based: \"Vivaldi Helper\" audio service."),
        SoundSource("Orion", .browser, ids: ["com.kagi.kagimacOS", "com.kagi.kagimacOS.RC"],
                    brand: 0x7B5CFA, audio: .webKitGPUProcess,
                    notes: "WebKit-based: audio in com.apple.WebKit.GPU, attributed via the responsible process like Safari."),
        SoundSource("DuckDuckGo", .browser, ids: ["com.duckduckgo.macos.browser"],
                    brand: 0xDE5833, audio: .webKitGPUProcess,
                    notes: "WebKit-based: audio in com.apple.WebKit.GPU, attributed via the responsible process."),

        // MARK: Music & streaming
        SoundSource("Music", .music, ids: ["com.apple.Music", "com.apple.iTunes"],
                    brand: 0xFA2D48, audio: .ownProcess,
                    notes: "Plays from its own process. Lossless/Hi-Res may switch the device sample rate; a tap follows. Exclusive (hog) mode is not used by Music."),
        SoundSource("Spotify", .music, ids: ["com.spotify.client"],
                    brand: 0x1DB954, audio: .ownProcess,
                    notes: "Native playback engine in the main process; CEF \"Spotify Helper\" processes carry UI and video-podcast audio. Both attribute to Spotify."),
        SoundSource("TIDAL", .music, ids: ["com.tidal.desktop"], web: ["listen.tidal.com"],
                    brand: nil, audio: .bundledHelpers,
                    notes: "Electron. Monochrome brand, so the system accent is used. Its \"Exclusive mode\" setting hogs the device: taps then hear nothing and the device can't be shared."),
        SoundSource("Deezer", .music, ids: ["com.deezer.deezer-desktop"], web: ["deezer.com"],
                    brand: 0xA238FF, audio: .bundledHelpers,
                    notes: "Electron: audio in \"Deezer Helper\" processes inside the bundle."),
        SoundSource("Amazon Music", .music, ids: ["com.amazon.music"], web: ["music.amazon.com"],
                    brand: 0x25D1DA, audio: .ownProcess,
                    notes: "Exclusive mode (Ultra HD setting) hogs the device; taps hear nothing while it's on."),
        SoundSource("YouTube Music", .music,
                    ids: ["com.github.th-ch.youtube-music", "com.google.Chrome.app.cinhimbnkkaeohfgghhklpknlkffjgod"],
                    web: ["music.youtube.com"], brand: 0xFF0000, audio: .bundledHelpers,
                    notes: "th-ch/youtube-music is Electron (helpers in bundle). The official Chrome PWA is a shim; its audio plays in Chrome's audio service and is attributed to Chrome."),
        SoundSource("SoundCloud", .music, ids: [], web: ["soundcloud.com"],
                    brand: 0xFF5500, audio: .bundledHelpers,
                    notes: "No native Mac app: web or PWA only, so audio belongs to the browser."),
        SoundSource("Pandora", .music, ids: ["com.pandora.desktop"], web: ["pandora.com"],
                    brand: 0x3668FF, audio: .bundledHelpers,
                    notes: "Electron desktop app."),
        SoundSource("Qobuz", .music, ids: ["com.qobuz.QobuzDesktop"], web: ["play.qobuz.com"],
                    brand: nil, audio: .ownProcess,
                    notes: "Monochrome brand. \"Exclusive mode\" hogs the device; taps hear nothing while it's on."),
        SoundSource("Cider", .music, ids: ["sh.cider.electron", "sh.cider.genten.mac"],
                    brand: 0xFA586A, audio: .bundledHelpers,
                    notes: "Electron Apple Music client."),
        SoundSource("Plexamp", .music, ids: ["tv.plex.plexamp"],
                    brand: 0xE5A00D, audio: .bundledHelpers,
                    notes: "Electron with a native audio engine helper."),
        SoundSource("Swinsian", .music, ids: ["com.swinsian.Swinsian"],
                    brand: nil, audio: .ownProcess,
                    notes: "Optional hog mode (\"exclusive access\") blocks taps."),
        SoundSource("VOX", .music, ids: ["com.coppertino.Vox"],
                    brand: 0xFF6A00, audio: .ownProcess,
                    notes: "Optional hog mode blocks taps."),
        SoundSource("Doppler", .music, ids: ["co.brushedtype.doppler-macos"],
                    brand: nil, audio: .ownProcess, notes: "Native AVFoundation player."),

        // MARK: Video
        SoundSource("TV", .video, ids: ["com.apple.TV"],
                    brand: nil, audio: .ownProcess,
                    notes: "Apple TV app. Monochrome brand. FairPlay content: see the DRM section of docs/SOUND_SOURCES.md."),
        SoundSource("QuickTime Player", .video, ids: ["com.apple.QuickTimePlayerX"],
                    brand: nil, audio: .ownProcess, notes: "AVFoundation in its own process."),
        SoundSource("VLC", .video, ids: ["org.videolan.vlc"],
                    brand: 0xFF8800, audio: .ownProcess,
                    notes: "Its own process via the auhal output module. VLC's optional exclusive (\"hog\") output for S/PDIF passthrough blocks taps."),
        SoundSource("IINA", .video, ids: ["com.colliderli.iina"],
                    brand: nil, audio: .ownProcess, notes: "mpv in-process (coreaudio AO). Exclusive mode (coreaudio-exclusive) blocks taps."),
        SoundSource("mpv", .video, ids: ["io.mpv"], brand: nil, audio: .ownProcess,
                    notes: "coreaudio AO in-process."),
        SoundSource("Infuse", .video, ids: ["com.firecore.infuse"],
                    brand: 0xF58220, audio: .ownProcess, notes: "Native player."),
        SoundSource("Plex", .video, ids: ["tv.plex.desktop", "tv.plex.plexmediaplayer", "tv.plex.htpc"],
                    web: ["app.plex.tv"], brand: 0xE5A00D, audio: .bundledHelpers,
                    notes: "New Plex desktop app is Electron + mpv; HTPC is Qt + mpv in-process."),
        SoundSource("Stremio", .video, ids: ["com.westbridge.stremio5-mac", "com.smartcodeltd.stremio", "com.stremio.stremio"],
                    web: ["web.stremio.com"], brand: 0x8A5AAB, audio: .ownProcess,
                    notes: "Stremio 5 plays through libmpv inside Stremio.app; the streaming server is a separate helper that makes no sound."),
        SoundSource("Prime Video", .video, ids: ["com.amazon.aiv.AIVApp"], web: ["primevideo.com"],
                    brand: 0x00A8E1, audio: .ownProcess, notes: "Native App Store app; FairPlay/Widevine protected."),
        SoundSource("Netflix", .video, ids: [], web: ["netflix.com"],
                    brand: 0xE50914, audio: .bundledHelpers,
                    notes: "No Mac app: browser or PWA, so audio belongs to the browser."),
        SoundSource("Disney+", .video, ids: [], web: ["disneyplus.com"],
                    brand: 0x0063E5, audio: .bundledHelpers,
                    notes: "No Mac app: browser or PWA, so audio belongs to the browser."),
        SoundSource("YouTube", .video, ids: ["com.google.Chrome.app.agimnkijcaahngcdmfeangaknmldooml"],
                    web: ["youtube.com", "www.youtube.com"], brand: 0xFF0000, audio: .bundledHelpers,
                    notes: "Web or Chrome PWA (shim); audio belongs to the browser."),
        SoundSource("Twitch", .video, ids: [], web: ["twitch.tv"],
                    brand: 0x9146FF, audio: .bundledHelpers,
                    notes: "No current Mac app (the desktop app was retired); browser or PWA."),

        // MARK: Calls & chat
        SoundSource("Zoom", .call, ids: ["us.zoom.xos"],
                    brand: 0x0B5CFF, audio: .ownProcess,
                    notes: "Meeting audio is played by zoom.us itself through voice-processing IO; also installs ZoomAudioDevice (a virtual device used for screen-share audio). Speaker test in Settings plays from zoom.us."),
        SoundSource("Microsoft Teams", .call, ids: ["com.microsoft.teams2", "com.microsoft.teams"],
                    brand: 0x5B5FC7, audio: .bundledHelpers,
                    notes: "New Teams (teams2) is WebView2/Edge-based with \"Microsoft Teams WebView Helper\" processes in the bundle; classic Teams was Electron. Installs MSTeamsAudioDevice for share audio."),
        SoundSource("Slack", .call, ids: ["com.tinyspeck.slackmacgap"],
                    brand: 0x4A154B, light: 0x611F69, dark: 0xE01E5A,
                    audio: .bundledHelpers,
                    notes: "Electron: huddle and notification audio from \"Slack Helper\" processes. Aubergine is too dark for dark surfaces, so dark mode uses Slack's raspberry."),
        SoundSource("Discord", .call, ids: ["com.hnc.Discord", "com.hnc.DiscordPTB", "com.hnc.DiscordCanary"],
                    brand: 0x5865F2, audio: .bundledHelpers,
                    notes: "Electron; voice uses a native module with voice-processing IO in the main/helper processes, all inside Discord.app."),
        SoundSource("FaceTime", .call, ids: ["com.apple.FaceTime"],
                    brand: 0x34C759, audio: .systemService,
                    notes: "Call audio is rendered by avconferenced (a system daemon) using voice-processing IO; it may not attribute to FaceTime. Ringtones play from FaceTime/callservicesd."),
        SoundSource("Messages", .call, ids: ["com.apple.MobileSMS"],
                    brand: 0x34C759, audio: .ownProcess, notes: "Audio messages play in-process."),
        SoundSource("WhatsApp", .call, ids: ["net.whatsapp.WhatsApp", "desktop.WhatsApp"],
                    brand: 0x25D366, audio: .ownProcess,
                    notes: "Current app is native Catalyst (net.whatsapp.WhatsApp); calls use voice-processing IO. desktop.WhatsApp is the retired Electron app."),
        SoundSource("Telegram", .call, ids: ["ru.keepcoder.Telegram", "org.telegram.desktop"],
                    brand: 0x26A5E4, audio: .ownProcess,
                    notes: "ru.keepcoder.Telegram is the native macOS app; org.telegram.desktop is the Qt app."),
        SoundSource("Signal", .call, ids: ["org.whispersystems.signal-desktop"],
                    brand: 0x3A76F0, audio: .bundledHelpers, notes: "Electron; calls via RingRTC in the bundle."),
        SoundSource("Webex", .call, ids: ["Cisco-Systems.Spark", "com.webex.meetingmanager"],
                    brand: 0x00BCEB, audio: .ownProcess,
                    notes: "Webex app plus the meeting helper; both inside Webex bundles."),
        SoundSource("Google Meet", .call, ids: ["com.google.Chrome.app.kjgfgldnnfoeklkmfkjfagphfepbbdan"],
                    web: ["meet.google.com"], brand: 0x00AC47, audio: .bundledHelpers,
                    notes: "Chrome PWA (shim); audio plays in Chrome's audio service and attributes to Chrome."),
        SoundSource("Skype", .call, ids: ["com.skype.skype"], brand: 0x00AFF0, audio: .bundledHelpers,
                    notes: "Retired 2025; Electron."),

        // MARK: Podcasts & audiobooks
        SoundSource("Podcasts", .podcast, ids: ["com.apple.podcasts"],
                    brand: 0x9B4DCA, audio: .ownProcess, notes: "AVFoundation in-process."),
        SoundSource("Books", .podcast, ids: ["com.apple.iBooksX"],
                    brand: 0xFF9500, audio: .ownProcess, notes: "Audiobooks play in-process."),
        SoundSource("Audible", .podcast, ids: ["com.audible.iphone"], web: ["audible.com"],
                    brand: 0xF8991C, audio: .ownProcess,
                    notes: "iPad app on Apple silicon, or web."),
        SoundSource("Overcast", .podcast, ids: ["fm.overcast.overcast"], web: ["overcast.fm"],
                    brand: 0xFC7E0F, audio: .ownProcess, notes: "iPad app on Apple silicon, or web."),
        SoundSource("Pocket Casts", .podcast, ids: ["au.com.shiftyjelly.PocketCasts"], web: ["pocketcasts.com"],
                    brand: 0xF43E37, audio: .bundledHelpers, notes: "Desktop app wraps the web player."),

        // MARK: Creative & streaming
        SoundSource("OBS", .creative, ids: ["com.obsproject.obs-studio"],
                    brand: nil, audio: .ownProcess,
                    notes: "Monitoring audio plays from obs itself. OBS also captures app audio with its own taps; routing OBS's monitor output works like any app."),
        SoundSource("Logic Pro", .creative, ids: ["com.apple.logic10"], brand: nil, audio: .ownProcess,
                    notes: "Pro-audio IO on its chosen device; large buffers. Routing a DAW elsewhere adds tap latency: not recommended while recording."),
        SoundSource("GarageBand", .creative, ids: ["com.apple.garageband10"], brand: 0xF58A1F, audio: .ownProcess,
                    notes: "Same caveats as Logic."),
        SoundSource("Ableton Live", .creative, ids: ["com.ableton.live"], brand: nil, audio: .ownProcess,
                    notes: "Uses its own device selection; tap latency matters while performing."),
        SoundSource("Final Cut Pro", .creative, ids: ["com.apple.FinalCut"], brand: nil, audio: .ownProcess,
                    notes: "AVFoundation playback in-process."),
        SoundSource("Audacity", .creative, ids: ["org.audacityteam.audacity"], brand: nil, audio: .ownProcess,
                    notes: "PortAudio/Core Audio in-process."),

        // MARK: Games
        SoundSource("Steam", .game, ids: ["com.valvesoftware.steam"],
                    brand: 0x1A9FFF, audio: .bundledHelpers,
                    notes: "Steam's UI audio comes from steamwebhelper (CEF) inside Steam.app. Games are separate apps with their own bundle IDs (often unsigned or generic, e.g. com.unity3d.player); Steam's ~/Applications shortcuts are shell stubs, not the game."),
    ]
}
