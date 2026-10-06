import AVFoundation

extension SoundCue {
    /// Writes every palette to `<directory>/<palette>/<cue>.wav` plus
    /// `<directory>/<palette>/_sequence.wav`, for auditioning. Returns all file URLs.
    @discardableResult
    static func exportAllPalettes(to directory: URL) throws -> [URL] {
        try SoundPalette.allCases.flatMap { palette in
            let folder = directory.appendingPathComponent(palette.rawValue, isDirectory: true)
            return try exportAll(to: folder, palette: palette) + [try exportSequence(to: folder, palette: palette)]
        }
    }

    /// Writes every cue of `palette` as a 48 kHz, 24-bit WAV. The whoosh is stereo,
    /// travelling left → right. Returns the file URLs.
    @discardableResult
    static func exportAll(to directory: URL, palette: SoundPalette = .default) throws -> [URL] {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return try allCases.map { cue in
            let url = directory.appendingPathComponent("\(cue.rawValue).wav")
            try cue.export(to: url, palette: palette)
            return url
        }
    }

    func export(to url: URL, palette: SoundPalette = .default) throws {
        let mono = renderMono(in: palette)
        if self == .whoosh {
            let (left, right) = Self.pannedWhoosh(mono, palette: palette, from: -0.8, to: 0.8)
            try Self.write([left, right], to: url)
        } else {
            try Self.write([mono], to: url)
        }
    }

    /// A realistic little interaction, so a palette's personality is heard at once:
    /// an app appears, it's turned on, the volume is nudged three detents, its sound
    /// jumps to another speaker, it's turned off, an error, then undo.
    @discardableResult
    static func exportSequence(to directory: URL, palette: SoundPalette) throws -> URL {
        let script: [(cue: SoundCue, at: Double)] = [
            (.arrive, 0.25), (.latchOn, 1.00),
            (.tick, 1.70), (.tick, 1.83), (.tick, 1.96),
            (.whoosh, 2.65), (.latchOff, 3.75), (.nudge, 4.55), (.undo, 5.40),
        ]
        let total = SoundSynthesis.frameCount(seconds: 6.0)
        var left = [Float](repeating: 0, count: total)
        var right = [Float](repeating: 0, count: total)
        let centre = SoundSynthesis.equalPower(0)
        for (cue, at) in script {
            let start = SoundSynthesis.frameCount(seconds: at)
            let mono = cue.renderMono(in: palette)
            let (l, r): ([Float], [Float]) = cue == .whoosh
                ? pannedWhoosh(mono, palette: palette, from: -0.8, to: 0.8)
                : (mono.map { $0 * centre.left }, mono.map { $0 * centre.right })
            for i in l.indices where start + i < total {
                left[start + i] += l[i]
                right[start + i] += r[i]
            }
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("_sequence.wav")
        try write([left, right], to: url)
        return url
    }

    private static func pannedWhoosh(_ mono: [Float], palette: SoundPalette, from: Float, to: Float) -> ([Float], [Float]) {
        var left = [Float](repeating: 0, count: mono.count)
        var right = [Float](repeating: 0, count: mono.count)
        let travel = whooshTravel(in: palette)
        mono.withUnsafeBufferPointer { m in
            travel.withUnsafeBufferPointer { t in
                left.withUnsafeMutableBufferPointer { l in
                    right.withUnsafeMutableBufferPointer { r in
                        panWhoosh(mono: m, travel: t, from: from, to: to, left: l.baseAddress!, right: r.baseAddress!)
                    }
                }
            }
        }
        return (left, right)
    }

    private static func write(_ channels: [[Float]], to url: URL) throws {
        let frames = channels[0].count
        guard let format = AVAudioFormat(standardFormatWithSampleRate: SoundSynthesis.sampleRate,
                                         channels: AVAudioChannelCount(channels.count)),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)),
              let data = buffer.floatChannelData
        else { throw CocoaError(.fileWriteUnknown) }
        buffer.frameLength = AVAudioFrameCount(frames)
        for (c, samples) in channels.enumerated() {
            samples.withUnsafeBufferPointer { data[c].update(from: $0.baseAddress!, count: frames) }
        }
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: SoundSynthesis.sampleRate,
            AVNumberOfChannelsKey: channels.count,
            AVLinearPCMBitDepthKey: 24,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
        ]
        try? FileManager.default.removeItem(at: url)
        let file = try AVAudioFile(forWriting: url, settings: settings,
                                   commonFormat: .pcmFormatFloat32, interleaved: false)
        try file.write(from: buffer)
    }
}
