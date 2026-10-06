import Foundation

struct AudioRoute: Identifiable, Codable, Equatable {
    static let systemDefaultOutputUID = "system-default"
    var id = UUID()
    let appBundleID: String
    let appName: String
    var outputUID: String
    var outputName: String
    /// New routes start on: adding a route is the request to hear it (UX_REVIEW §1.1).
    /// Saved routes always encode this key, so decoding keeps each stored value.
    var enabled = true
    var volume: Float = 1
}
