import CoreAudio
import Foundation
import IOKit

/// What Core Audio says about an output, plus the `DeviceKind` resolved from it.
///
/// Resolution uses only Core Audio properties, the device name and this Mac's own
/// product name, so it needs no Bluetooth permission and never spawns a process.
struct DeviceIdentity: Hashable, Sendable {
    /// `kAudioDevicePropertyTransportType` (e.g. `kAudioDeviceTransportTypeBluetooth`).
    let transportType: UInt32
    /// `kAudioDevicePropertyModelUID`, when the driver provides one.
    let modelUID: String?
    /// `kAudioObjectPropertyManufacturer`, when the driver provides one.
    let manufacturer: String?
    let kind: DeviceKind

    static let unknown = DeviceIdentity(transportType: 0, modelUID: nil, manufacturer: nil, kind: .speaker)

    /// Reads the identity of a live Core Audio device.
    static func read(_ id: AudioObjectID, uid: String, name: String) -> DeviceIdentity {
        let transport = AudioHardwareCatalog.number(id, kAudioDevicePropertyTransportType)
        let model = AudioHardwareCatalog.string(id, kAudioDevicePropertyModelUID)
        let manufacturer = AudioHardwareCatalog.string(id, kAudioObjectPropertyManufacturer)
        let kind = resolve(transport: transport, modelUID: model, manufacturer: manufacturer,
                           name: name, uid: uid, macForm: thisMacForm)
        return DeviceIdentity(transportType: transport, modelUID: model, manufacturer: manufacturer, kind: kind)
    }

    /// The decision table, most specific evidence first: an Apple product ID in the
    /// model UID, then the transport, then the name.
    static func resolve(transport: UInt32, modelUID: String?, manufacturer: String?,
                        name: String, uid: String, macForm: DeviceKind.MacForm) -> DeviceKind {
        let lowerName = name.lowercased()
        let isApple = manufacturer?.localizedCaseInsensitiveContains("apple") == true
        let model = modelUID ?? ""

        switch transport {
        case kAudioDeviceTransportTypeVirtual, kAudioDeviceTransportTypeAggregate,
             kAudioDeviceTransportTypeAutoAggregate:
            return .virtual(virtualKind(transport: transport, name: lowerName, uid: uid, model: model,
                                        manufacturer: manufacturer ?? ""))

        case kAudioDeviceTransportTypeBuiltIn:
            // The headphone jack is its own built-in device on Apple silicon Macs.
            if uid.localizedCaseInsensitiveContains("headphone") || lowerName.contains("headphone") {
                return .headphoneJack
            }
            return .macSpeakers(macForm)

        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE:
            if let kind = appleProduct(inModelUID: model, trusted: isApple || looksApple(lowerName)) { return kind }
            if let kind = appleProduct(fromName: lowerName) { return kind }
            return looksLikeSpeaker(lowerName) ? .speaker : .headphones

        case kAudioDeviceTransportTypeAirPlay:
            if let homePod = DeviceKind.homePodModelIdentifiers.first(where: { model.contains($0.key) })?.value {
                return .homePod(homePod)
            }
            if lowerName.contains("homepod mini") { return .homePod(.mini) }
            if lowerName.contains("homepod") { return .homePod(.original) }
            return .airPlay

        case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort:
            return .display

        case kAudioDeviceTransportTypeUSB, kAudioDeviceTransportTypeThunderbolt:
            if isApple && lowerName.contains("studio display") { return .studioDisplay }
            if lowerName.contains("display") {
                return .display
            }
            if let kind = appleProduct(fromName: lowerName) { return kind }
            if lowerName.contains("headphone") || lowerName.contains("headset") || lowerName.contains("earpods") {
                return .headphones
            }
            return looksLikeSpeaker(lowerName) ? .speaker : .usbInterface

        default:
            if let kind = appleProduct(fromName: lowerName) { return kind }
            return looksLikeSpeaker(lowerName) ? .speaker : (lowerName.contains("headphone") ? .headphones : .speaker)
        }
    }

    // MARK: - Evidence

    /// Finds an Apple Bluetooth product ID in a model UID. Accepts the shapes seen in
    /// the wild: hex tokens next to the Apple vendor ID ("…:004C:2027", "2027 4c")
    /// and the decimal `Device1,8231` identifier form. A bare "20xx" token is only
    /// believed when the device otherwise looks like Apple's (`trusted`).
    static func appleProduct(inModelUID model: String, trusted: Bool) -> DeviceKind? {
        guard !model.isEmpty else { return nil }
        if let range = model.range(of: #"Device1,(\d{4,5})"#, options: .regularExpression) {
            let digits = model[range].drop { $0 != "," }.dropFirst()
            if let id = UInt16(digits), let kind = DeviceKind.appleBluetoothProducts[id] { return kind }
        }
        let tokens = model.split { !$0.isHexDigit }.map { $0.lowercased() }
        let hasAppleVendor = tokens.contains { $0 == "4c" || $0 == "004c" || $0 == "76" }
        guard hasAppleVendor || trusted else { return nil }
        for token in tokens where token.count == 4 {
            if let id = UInt16(token, radix: 16), let kind = DeviceKind.appleBluetoothProducts[id] { return kind }
        }
        return nil
    }

    /// Product from the name people see ("Vijay's AirPods Pro"). Only used when the
    /// model UID carried no product ID, so the generation is the safest guess for
    /// the line (the current model), never a wrong specific one.
    static func appleProduct(fromName name: String) -> DeviceKind? {
        if name.contains("airpods max") { return .airPods(.max) }
        if name.contains("airpods pro") { return .airPods(.pro1) }
        if name.contains("airpods") { return .airPods(.gen1) }
        if name.contains("beats pill") { return .beats(.pill) }
        if name.contains("powerbeats pro") { return .beats(.powerbeatsPro) }
        if name.contains("powerbeats") { return .beats(.powerbeats4) }
        if name.contains("beats studio buds") { return .beats(.studioBuds) }
        if name.contains("beats fit pro") { return .beats(.fitPro) }
        if name.contains("beats studio") { return .beats(.studioPro) }
        if name.contains("beats solo buds") { return .beats(.soloBuds) }
        if name.contains("beats solo") { return .beats(.solo4) }
        if name.contains("beats flex") { return .beats(.flex) }
        return nil
    }

    private static func looksApple(_ name: String) -> Bool {
        name.contains("airpods") || name.contains("beats")
    }

    private static func looksLikeSpeaker(_ name: String) -> Bool {
        ["speaker", "soundlink", "boom", "flip", "charge", "pill", "sonos", "soundbar", "sound bar",
         "homepod", "echo", "stanmore", "marshall", "jbl", "soundcore", "bose home", "subwoofer"]
            .contains { name.contains($0) }
            && !name.contains("headphone") && !name.contains("buds")
    }

    private static func virtualKind(transport: UInt32, name: String, uid: String, model: String,
                                    manufacturer: String) -> DeviceKind.VirtualKind {
        let haystack = [name, uid, model, manufacturer].joined(separator: " ").lowercased()
        let meeting = ["teams", "zoom", "webex", "msloopback", "google meet", "skype", "discord", "slack", "around"]
        if meeting.contains(where: haystack.contains) { return .meeting }
        if transport == kAudioDeviceTransportTypeAggregate || transport == kAudioDeviceTransportTypeAutoAggregate {
            return .aggregate
        }
        return .loopback
    }

    // MARK: - This Mac

    /// The form of the Mac we're running on, from its product name
    /// ("MacBook Pro (14-inch, 2021)"), falling back to `hw.model`.
    static let thisMacForm: DeviceKind.MacForm = {
        let name = productName() ?? hardwareModel() ?? ""
        if name.hasPrefix("MacBook") { return .laptop }
        if name.hasPrefix("iMac") { return .iMac }
        if name.hasPrefix("Mac mini") || name.hasPrefix("Macmini") { return .mini }
        if name.hasPrefix("Mac Studio") { return .studio }
        if name.hasPrefix("Mac Pro") || name.hasPrefix("MacPro") { return .pro }
        return .unknown
    }()

    private static func productName() -> String? {
        let entry = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/product")
        guard entry != 0 else { return nil }
        defer { IOObjectRelease(entry) }
        guard let value = IORegistryEntryCreateCFProperty(entry, "product-name" as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? Data else { return nil }
        return String(decoding: value.prefix { $0 != 0 }, as: UTF8.self)
    }

    private static func hardwareModel() -> String? {
        var size = 0
        guard sysctlbyname("hw.model", nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var bytes = [CChar](repeating: 0, count: size)
        guard sysctlbyname("hw.model", &bytes, &size, nil, 0) == 0 else { return nil }
        return String(decoding: bytes.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }
}
