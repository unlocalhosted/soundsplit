import Foundation

/// What an output physically *is*, as precisely as Core Audio lets us tell.
/// Resolved by `DeviceIdentity.resolve`; drives the device's name, glyph and
/// landing cue.
enum DeviceKind: Hashable, Sendable {
    case airPods(AirPodsModel)
    case beats(BeatsModel)
    case homePod(HomePodModel)
    /// Apple Studio Display's built-in speakers (a USB audio device).
    /// Pro Display XDR has no speakers, so it never appears as an output.
    case studioDisplay
    /// This Mac's own speakers.
    case macSpeakers(MacForm)
    /// Something plugged into the Mac's headphone jack.
    case headphoneJack
    case headphones
    case speaker
    /// HDMI / DisplayPort audio (a TV or monitor).
    case display
    /// An AirPlay receiver we can't name more precisely (Apple TV, third-party).
    case airPlay
    /// A USB audio interface or DAC (desk audio box).
    case usbInterface
    case virtual(VirtualKind)

    enum AirPodsModel: String, Sendable, CaseIterable {
        case gen1, gen2, gen3, gen4, gen4ANC, gen5
        case pro1, pro2, pro2USBC, pro3
        case max, maxUSBC, max2
    }

    enum BeatsModel: String, Sendable, CaseIterable {
        case powerbeats3, beatsX, solo3, studio3, powerbeatsPro, soloPro, powerbeats4, flex
        case studioBuds, fitPro, studioBudsPlus, studioPro, pill, powerbeatsPro2, solo4, soloBuds, powerbeatsFit
    }

    enum HomePodModel: String, Sendable, CaseIterable { case original, second, mini }

    enum MacForm: String, Sendable { case laptop, iMac, mini, studio, pro, unknown }

    enum VirtualKind: String, Sendable {
        /// A user-built Multi-Output or aggregate device.
        case aggregate
        /// Recording plumbing: BlackHole, Loopback, Soundflower, etc.
        case loopback
        /// A meeting app's private device: Teams, Zoom, Webex, etc.
        case meeting
    }

    /// The family a kind belongs to; landing cues and glyphs are chosen per family.
    enum Category: String, Sendable, CaseIterable {
        case headphones, speaker, airPlay, display, builtIn, interface, virtual
    }

    /// How a device should be offered as a destination in "Plays on".
    enum Prominence: Sendable, Comparable {
        /// Listed normally.
        case primary
        /// Listed after real hardware, visually quieter (aggregates, loopback drivers):
        /// legitimate for people who record or build Multi-Output devices on purpose.
        case secondary
        /// Not offered: routing an app into a meeting app's device would send it into a call.
        case hidden
    }

    var category: Category {
        switch self {
        case .airPods, .headphones, .headphoneJack: .headphones
        case .beats(let model): model.isSpeaker ? .speaker : .headphones
        case .speaker: .speaker
        case .homePod, .airPlay: .airPlay
        case .studioDisplay, .display: .display
        case .macSpeakers: .builtIn
        case .usbInterface: .interface
        case .virtual: .virtual
        }
    }

    var prominence: Prominence {
        switch self {
        case .virtual(.meeting): .hidden
        case .virtual: .secondary
        default: .primary
        }
    }

    /// A product name when we know one ("AirPods Pro 3"), for subtitles and
    /// accessibility. `nil` for generic kinds: the device's own name is better.
    var productName: String? {
        switch self {
        case .airPods(let model): model.productName
        case .beats(let model): model.productName
        case .homePod(.original): "HomePod"
        case .homePod(.second): "HomePod (2nd generation)"
        case .homePod(.mini): "HomePod mini"
        case .studioDisplay: "Studio Display"
        case .macSpeakers(let form): form.productName.map { "\($0) speakers" }
        default: nil
        }
    }
}

extension DeviceKind.AirPodsModel {
    var productName: String {
        switch self {
        case .gen1: "AirPods"
        case .gen2: "AirPods (2nd generation)"
        case .gen3: "AirPods (3rd generation)"
        case .gen4: "AirPods 4"
        case .gen4ANC: "AirPods 4 with Active Noise Cancellation"
        case .gen5: "AirPods 5"
        case .pro1: "AirPods Pro"
        case .pro2: "AirPods Pro 2"
        case .pro2USBC: "AirPods Pro 2 (USB-C)"
        case .pro3: "AirPods Pro 3"
        case .max: "AirPods Max"
        case .maxUSBC: "AirPods Max (USB-C)"
        case .max2: "AirPods Max 2"
        }
    }
}

extension DeviceKind.BeatsModel {
    var isSpeaker: Bool { self == .pill }

    var productName: String {
        switch self {
        case .powerbeats3: "Powerbeats3"
        case .beatsX: "BeatsX"
        case .solo3: "Beats Solo3"
        case .studio3: "Beats Studio3"
        case .powerbeatsPro: "Powerbeats Pro"
        case .soloPro: "Beats Solo Pro"
        case .powerbeats4: "Powerbeats"
        case .flex: "Beats Flex"
        case .studioBuds: "Beats Studio Buds"
        case .fitPro: "Beats Fit Pro"
        case .studioBudsPlus: "Beats Studio Buds +"
        case .studioPro: "Beats Studio Pro"
        case .pill: "Beats Pill"
        case .powerbeatsPro2: "Powerbeats Pro 2"
        case .solo4: "Beats Solo 4"
        case .soloBuds: "Beats Solo Buds"
        case .powerbeatsFit: "Powerbeats Fit"
        }
    }
}

extension DeviceKind.MacForm {
    var productName: String? {
        switch self {
        case .laptop: "MacBook"
        case .iMac: "iMac"
        case .mini: "Mac mini"
        case .studio: "Mac Studio"
        case .pro: "Mac Pro"
        case .unknown: nil
        }
    }
}

// MARK: - Apple Bluetooth product IDs

extension DeviceKind {
    /// Apple (vendor 0x004C) Bluetooth product IDs for audio accessories, as reported
    /// by `system_profiler SPBluetoothDataType` ("Product ID") and embedded in some
    /// Core Audio model UIDs. Cross-checked against MagicPodsCore's `AapModelIds.h`
    /// and MacTools' `AppleHeadphoneSupport.swift`; 0x2027 (AirPods Pro 3) and 0x2014
    /// (AirPods Pro 2) confirmed against real hardware paired with this Mac.
    static let appleBluetoothProducts: [UInt16: DeviceKind] = [
        0x2002: .airPods(.gen1), 0x200F: .airPods(.gen2), 0x2013: .airPods(.gen3),
        0x2019: .airPods(.gen4), 0x201B: .airPods(.gen4ANC), 0x201C: .airPods(.gen4),
        0x201E: .airPods(.gen4), 0x2020: .airPods(.gen4),
        0x2030: .airPods(.gen5), 0x2036: .airPods(.gen5),
        0x200E: .airPods(.pro1), 0x2014: .airPods(.pro2), 0x2024: .airPods(.pro2USBC),
        0x2027: .airPods(.pro3),
        0x200A: .airPods(.max), 0x201F: .airPods(.maxUSBC), 0x202D: .airPods(.max2),
        0x2003: .beats(.powerbeats3), 0x2005: .beats(.beatsX), 0x2006: .beats(.solo3),
        0x2009: .beats(.studio3), 0x200B: .beats(.powerbeatsPro), 0x200C: .beats(.soloPro),
        0x200D: .beats(.powerbeats4), 0x2010: .beats(.flex), 0x2011: .beats(.studioBuds),
        0x2012: .beats(.fitPro), 0x2016: .beats(.studioBudsPlus), 0x2017: .beats(.studioPro),
        0x201A: .beats(.pill), 0x201D: .beats(.powerbeatsPro2), 0x2025: .beats(.solo4),
        0x2026: .beats(.soloBuds), 0x202F: .beats(.powerbeatsFit),
    ]

    /// HomePod hardware identifiers as AirPlay reports them in a model UID.
    static let homePodModelIdentifiers: [String: HomePodModel] = [
        "AudioAccessory1,1": .original, "AudioAccessory1,2": .original,
        "AudioAccessory5,1": .mini, "AudioAccessory6,1": .second,
    ]
}
