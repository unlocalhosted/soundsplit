import Foundation

extension LandingCue {
    /// Writes `<directory>/<cue>.wav` for every landing cue plus `_sequence.wav`, for
    /// auditioning. The sequence plays the family alone (headphones → built-in),
    /// then each again in context: the Glass whoosh travelling left → right with
    /// the landing cue arriving on its ping. Returns the file URLs.
    @discardableResult
    static func exportAll(to directory: URL) throws -> [URL] {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var urls = try allCases.map { cue in
            let url = directory.appendingPathComponent("\(cue.rawValue).wav")
            try SoundCue.write([cue.renderMono()], to: url)
            return url
        }
        urls.append(try exportSequence(to: directory))
        return urls
    }

    private static func exportSequence(to directory: URL) throws -> URL {
        typealias S = SoundSynthesis
        let order: [LandingCue] = [.headphones, .speaker, .airPlay, .display, .builtIn]
        let gap = 0.8, contextGap = 1.3
        let total = S.frameCount(seconds: 0.25 + gap * Double(order.count) + contextGap * Double(order.count) + 0.5)
        var left = [Float](repeating: 0, count: total)
        var right = [Float](repeating: 0, count: total)
        func mix(_ l: [Float], _ r: [Float], at seconds: Double) {
            let start = S.frameCount(seconds: seconds)
            for i in l.indices where start + i < total {
                left[start + i] += l[i]
                right[start + i] += r[i]
            }
        }
        let centre = S.equalPower(0)
        var t = 0.25
        for cue in order {
            let mono = cue.renderMono()
            mix(mono.map { $0 * centre.left }, mono.map { $0 * centre.right }, at: t)
            t += gap
        }
        // In context: the whoosh travels left → right; the landing cue arrives on
        // its ping at the destination's side.
        let palette = SoundPalette.glass
        let whoosh = SoundCue.whoosh.renderMono(in: palette)
        let travel = SoundCue.whooshTravel(in: palette)
        let target = S.equalPower(0.8)
        for cue in order {
            var wl = [Float](repeating: 0, count: whoosh.count), wr = wl
            for n in whoosh.indices {
                let gains = S.equalPower(-0.8 + 1.6 * travel[n])
                wl[n] = whoosh[n] * gains.left
                wr[n] = whoosh[n] * gains.right
            }
            mix(wl, wr, at: t)
            let mono = cue.renderMono()
            mix(mono.map { $0 * target.left }, mono.map { $0 * target.right }, at: t + palette.whooshLanding)
            t += contextGap
        }
        let url = directory.appendingPathComponent("_sequence.wav")
        try SoundCue.write([left, right], to: url)
        return url
    }
}
