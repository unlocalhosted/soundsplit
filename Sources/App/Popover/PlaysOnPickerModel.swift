import SwiftUI

// The "Plays on" picker's inputs and the one derivation from data to list (grouping, order,
// what is offered, what is spoken). Rendering lives in PlaysOnPicker.swift; nothing here draws.

/// One output the picker can offer. Built by the panel from `AudioDevice` (uid, name,
/// `identity.kind`); the gallery builds it from fixtures. The picker never reads Core Audio.
struct PlaysOnDevice: Identifiable, Equatable, Sendable {
    /// Device UID (`PlaysOn.device(uid:)`).
    var id: String
    /// Full name, shown in the list and spoken ("Kitchen HomePod").
    var name: String
    /// What fits in the row's chip ("HomePod").
    var shortName: String
    var kind: DeviceKind
    /// False while a chosen device is away; it stays listed (dimmed) so the choice is always visible.
    var isConnected: Bool

    init(id: String, name: String, shortName: String? = nil, kind: DeviceKind, isConnected: Bool = true) {
        self.id = id
        self.name = name
        self.shortName = shortName ?? name
        self.kind = kind
        self.isConnected = isConnected
    }

    var icon: Icon { kind.icon }

    /// The row's chip face for this device (`AppRow.destination`).
    func destination(isMacOutput: Bool) -> AppRowDestination {
        AppRowDestination(id: id, name: name, shortName: shortName, transport: kind.glyphFamily, isMacOutput: isMacOutput)
    }

    /// A plain word for what the device is, for VoiceOver ("AirPods Pro, headphones").
    var kindWord: String {
        switch kind.category {
        case .headphones: "headphones"
        case .speaker: "speaker"
        case .airPlay: "AirPlay speaker"
        case .display: "display"
        case .builtIn: "built-in speakers"
        case .interface: "audio interface"
        case .virtual: "virtual device"
        }
    }
}

/// One line of the list.
struct PlaysOnItem: Identifiable, Equatable {
    enum Role: Equatable {
        /// "Same as Mac · <the Mac's device>". Always first.
        case sameAsMac(mac: PlaysOnDevice)
        case device(PlaysOnDevice)
    }

    enum Group: Equatable {
        case follow, primary, secondary
    }

    let role: Role
    let group: Group
    /// Carries the checkmark. Exactly one item is checked (invariant).
    let isChecked: Bool

    var id: String {
        switch role {
        case .sameAsMac: PlaysOnItem.sameAsMacID
        case .device(let d): d.id
        }
    }

    static let sameAsMacID = "__same-as-mac"

    var playsOn: PlaysOn {
        switch role {
        case .sameAsMac: .sameAsMac
        case .device(let d): .device(uid: d.id, name: d.name)
        }
    }

    /// The glyph: the device itself, or for Same as Mac the device the Mac uses (the chip's face after picking).
    var device: PlaysOnDevice {
        switch role {
        case .sameAsMac(let mac): mac
        case .device(let d): d
        }
    }

    var isSameAsMac: Bool { if case .sameAsMac = role { true } else { false } }

    /// An away device can be seen (it is the choice) but not picked again.
    var isAvailable: Bool { isSameAsMac || device.isConnected }

    var title: String { isSameAsMac ? "Same as Mac" : device.name }
    /// Secondary words after the title: the Mac's device, or "away".
    var detail: String? {
        if isSameAsMac { return device.name }
        return device.isConnected ? nil : "away"
    }

    /// "AirPods Pro, headphones" / "Same as Mac, MacBook Pro Speakers" / "AirPods Pro, headphones, away".
    var accessibilityLabel: String {
        if isSameAsMac { return "Same as Mac, \(device.name)" }
        return device.isConnected ? "\(device.name), \(device.kindWord)" : "\(device.name), \(device.kindWord), away"
    }
}

/// The list for one app: Same as Mac, then real hardware, then (under a quiet divider) virtual
/// devices. Meeting-app devices are never offered. Pure function of the inputs.
struct PlaysOnPickerContent: Equatable {
    let items: [PlaysOnItem]

    init(devices: [PlaysOnDevice], macOutputID: String, current: PlaysOn) {
        let chosenID: String? = if case .device(let uid, _) = current { uid } else { nil }
        var all = devices
        // The chosen device is always visible, even when Core Audio no longer lists it.
        if case .device(let uid, let name) = current, !devices.contains(where: { $0.id == uid }) {
            all.append(PlaysOnDevice(id: uid, name: name, kind: .speaker, isConnected: false))
        }
        let offered = all.filter { d in
            (d.isConnected || d.id == chosenID) && (d.kind.prominence != .hidden || d.id == chosenID)
        }
        let mac = all.first { $0.id == macOutputID }
            ?? PlaysOnDevice(id: macOutputID, name: "Mac", kind: .macSpeakers(DeviceIdentity.thisMacForm))
        let order: (PlaysOnDevice, PlaysOnDevice) -> Bool = { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        let primary = offered.filter { $0.kind.prominence == .primary }.sorted(by: order)
        let secondary = offered.filter { $0.kind.prominence != .primary }.sorted(by: order)

        items = [PlaysOnItem(role: .sameAsMac(mac: mac), group: .follow, isChecked: chosenID == nil)]
            + primary.map { PlaysOnItem(role: .device($0), group: .primary, isChecked: $0.id == chosenID) }
            + secondary.map { PlaysOnItem(role: .device($0), group: .secondary, isChecked: $0.id == chosenID) }
    }

    var checkedIndex: Int { items.firstIndex(where: \.isChecked) ?? 0 }

    /// Keyboard movement skips items that can't be picked.
    func index(after i: Int, step: Int) -> Int {
        var j = i
        repeat {
            j += step
            if j < 0 || j >= items.count { return i }
        } while !items[j].isAvailable
        return j
    }

    var firstAvailable: Int { items.firstIndex(where: \.isAvailable) ?? 0 }
    var lastAvailable: Int { items.lastIndex(where: \.isAvailable) ?? 0 }
}
