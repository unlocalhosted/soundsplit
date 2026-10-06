import AppKit
import SwiftUI

/// Column tracks shared by every row of one list — a subgrid:
///
///     [app icon] [name] [level bar ················] [device chip]
///       fixed    fixed   the rest (same for all rows)  list-wide width
///
/// The list container owns the widths, not each row, so across rows the chips are one width on one
/// trailing edge, every level bar starts and ends at the same x, and nothing changes width when a
/// row's device or state changes (the jump's pulse, glint and squash play inside a constant frame).
///
/// The chip track is the widest chip any row of the list could show — every device label plus
/// "Same as Mac" — clamped to `ColumnTrack.chipMin…chipMax`. It is measured from the text with
/// AppKit (no GeometryReader, no preference round trip, so no layout feedback), and memoised per
/// label set: it is computed again only when the set of devices changes, never per frame.
///
/// Containers publish it with `.appRowColumns(deviceLabels:)`. A row used alone (onboarding) falls
/// back to measuring its own possible labels: its device and "Same as Mac".
struct AppRowColumns: Equatable, Sendable {
    /// Width of the device chip track (also the "Same as Mac" face, which draws no glass).
    var chip: CGFloat

    /// Columns for a list whose rows may show any of `deviceLabels` (short names), or "Same as Mac".
    @MainActor static func measuring(deviceLabels: [String]) -> AppRowColumns {
        let labels = Array(Set(deviceLabels + [AppRowChipFace.sameAsMacLabel])).sorted()
        let key = labels.joined(separator: "\u{1F}")
        if let cached = cache[key] { return cached }
        let widest = labels.map(textWidth).max() ?? 0
        let columns = AppRowColumns(chip: min(ColumnTrack.chipMax, max(ColumnTrack.chipMin, chipChrome + widest)))
        cache[key] = columns
        return columns
    }

    // MARK: Measurement

    @MainActor private static var cache: [String: AppRowColumns] = [:]

    /// Everything in the chip that is not the label: padding, device glyph, chevron and their gaps
    /// (mirrors `AppRowChip.content`).
    @MainActor private static let chipChrome: CGFloat = {
        let chevron = NSImage(systemSymbolName: "chevron.down", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: AppRowMetrics.chevronSize, weight: .semibold))?.size.width ?? 8
        return AppRowMetrics.chipLeading + AppRowMetrics.deviceIcon + AppRowMetrics.chipSpacing
            + AppRowMetrics.chipSpacing + ceil(chevron) + AppRowMetrics.chipTrailing
    }()

    /// The label's font: `.callout.weight(.medium)`, as AppKit sees it.
    @MainActor private static let labelFont: NSFont = {
        NSFont.systemFont(ofSize: NSFont.preferredFont(forTextStyle: .callout).pointSize, weight: .medium)
    }()

    @MainActor private static func textWidth(_ text: String) -> CGFloat {
        // +1: SwiftUI's text layout rounds differently from AppKit's; never truncate a label that fits.
        ceil((text as NSString).size(withAttributes: [.font: labelFont]).width) + 1
    }
}

private struct AppRowColumnsKey: EnvironmentKey {
    static let defaultValue: AppRowColumns? = nil
}

extension EnvironmentValues {
    /// The list's shared column tracks; nil when a row is used alone.
    var appRowColumns: AppRowColumns? {
        get { self[AppRowColumnsKey.self] }
        set { self[AppRowColumnsKey.self] = newValue }
    }
}

extension View {
    /// Shares one set of column tracks among every `AppRow` (and its "Plays on" list) inside: pass
    /// the short names of all devices the rows may show. Measured once per device set.
    @MainActor func appRowColumns(deviceLabels: [String]) -> some View {
        environment(\.appRowColumns, AppRowColumns.measuring(deviceLabels: deviceLabels))
    }
}
