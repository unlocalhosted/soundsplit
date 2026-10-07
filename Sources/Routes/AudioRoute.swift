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

extension AudioRoute {
    enum CodingKeys: String, CodingKey {
        case id, appBundleID, appName, outputUID, outputName, enabled, volume
    }

    /// Tolerant of files written by other versions: only the app's bundle ID is required.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let bundleID = try c.decode(String.self, forKey: .appBundleID)
        guard !bundleID.isEmpty else {
            throw DecodingError.dataCorruptedError(forKey: .appBundleID, in: c, debugDescription: "empty bundle ID")
        }
        let outputUID = (try? c.decodeIfPresent(String.self, forKey: .outputUID)) ?? nil
        self.init(id: ((try? c.decodeIfPresent(UUID.self, forKey: .id)) ?? nil) ?? UUID(),
                  appBundleID: bundleID,
                  appName: ((try? c.decodeIfPresent(String.self, forKey: .appName)) ?? nil) ?? bundleID,
                  outputUID: outputUID ?? AudioRoute.systemDefaultOutputUID,
                  outputName: ((try? c.decodeIfPresent(String.self, forKey: .outputName)) ?? nil) ?? "System default",
                  enabled: ((try? c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? nil) ?? true,
                  volume: AudioRoute.sanitized(((try? c.decodeIfPresent(Float.self, forKey: .volume)) ?? nil) ?? 1))
    }

    /// 0…1; anything non-finite becomes full volume rather than NaN gain.
    static func sanitized(_ volume: Float) -> Float {
        volume.isFinite ? min(1, max(0, volume)) : 1
    }
}
