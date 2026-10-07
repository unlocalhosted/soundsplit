// Exports the real app icons used by the prototype from apps installed on this Mac.
// Run from the repo root:  xcrun swift prototype/onboarding-v2/export-app-icons.swift
// NSWorkspace renders asset-catalog and .icns icons alike, exactly as Finder and the Dock show them.
import AppKit

let apps = [
    ("music", "/System/Applications/Music.app"),
    ("zoom", "/Applications/zoom.us.app"),
    ("chrome", "/Applications/Google Chrome.app"),
]
let out = URL(fileURLWithPath: "prototype/onboarding-v2/icons/apps", isDirectory: true)
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
for (name, path) in apps {
    guard FileManager.default.fileExists(atPath: path) else { print("missing \(path)"); continue }
    let icon = NSWorkspace.shared.icon(forFile: path)
    let px = 256
    guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                                     hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { continue }
    rep.size = NSSize(width: px, height: px)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    icon.draw(in: NSRect(x: 0, y: 0, width: px, height: px), from: .zero, operation: .copy, fraction: 1)
    NSGraphicsContext.restoreGraphicsState()
    try rep.representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent("\(name).png"))
    print("wrote \(name).png from \(path)")
}
