import Foundation
import os

/// Runs an AVFoundation/AppKit call that reports misuse by raising an Objective-C exception
/// (e.g. `AVAudioPlayerNode.play()` on an engine that stopped between the `isRunning` check and
/// the call, on another thread). Swift can't catch those; uncaught they abort the app. Here they
/// are caught in the bridge, logged, and reported as `false` so the caller can skip the cue.
@discardableResult
func catchingObjCException(_ what: String, _ body: () -> Void) -> Bool {
    guard let failure = SSCatchObjCException(body) else { return true }
    Logger(subsystem: "com.unlocalhosted.soundsplit", category: "Sound")
        .error("\(what, privacy: .public) raised \(failure as String, privacy: .public)")
    return false
}
