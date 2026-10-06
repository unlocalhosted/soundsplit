import Foundation

struct AudioRoute: Identifiable, Codable, Equatable {
    static let systemDefaultOutputUID = "system-default"
    var id = UUID()
    let appBundleID: String
    let appName: String
    var outputUID: String
    var outputName: String
    var enabled = false
    var volume: Float = 1
}
