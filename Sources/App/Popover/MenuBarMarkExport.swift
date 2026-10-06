import AppKit

/// `--export-menubar-marks=<dir>`: writes every `MenuBarMark` state as an 18 pt @2x PNG, drawn
/// black on clear and white on clear (light / dark menu bar), then exits. No RouteStore, no audio.
enum MenuBarMarkExport {
    static let prefix = "--export-menubar-marks="

    static var directory: URL? {
        ProcessInfo.processInfo.arguments.first { $0.hasPrefix(prefix) }
            .map { URL(fileURLWithPath: String($0.dropFirst(prefix.count)), isDirectory: true) }
    }

    @MainActor static func run(to directory: URL) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for mark in MenuBarMark.allCases {
            for (suffix, colour) in [("light", NSColor.black), ("dark", NSColor.white)] {
                let image = mark.image()
                let pixels = Int(image.size.width * 2)
                guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
                                                 samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                                 bytesPerRow: 0, bitsPerPixel: 0) else { continue }
                rep.size = image.size
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
                let rect = NSRect(origin: .zero, size: image.size)
                image.draw(in: rect)
                colour.set()
                rect.fill(using: .sourceIn)   // template: colour by alpha, as the menu bar does
                NSGraphicsContext.restoreGraphicsState()
                let url = directory.appendingPathComponent("menubar-\(mark.rawValue)-\(suffix).png")
                try? rep.representation(using: .png, properties: [:])?.write(to: url)
            }
        }
    }
}
