import AVFoundation

extension SoundCue {
    /// Writes every cue as a 48 kHz, 24-bit WAV so a human can audition them.
    /// The whoosh is exported in stereo, travelling left → right. Returns the file URLs.
    @discardableResult
    static func exportAll(to directory: URL) throws -> [URL] {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return try allCases.map { cue in
            let url = directory.appendingPathComponent("\(cue.rawValue).wav")
            try cue.export(to: url)
            return url
        }
    }

    func export(to url: URL) throws {
        let mono = renderMono()
        let channels: AVAudioChannelCount = self == .whoosh ? 2 : 1
        guard let format = AVAudioFormat(standardFormatWithSampleRate: SoundSynthesis.sampleRate, channels: channels),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(mono.count)),
              let data = buffer.floatChannelData
        else { throw CocoaError(.fileWriteUnknown) }
        buffer.frameLength = AVAudioFrameCount(mono.count)
        if channels == 2 {
            let travel = Self.whooshTravel()
            mono.withUnsafeBufferPointer { monoPointer in
                travel.withUnsafeBufferPointer { travelPointer in
                    Self.panWhoosh(mono: monoPointer, travel: travelPointer, from: -0.8, to: 0.8,
                                   left: data[0], right: data[1])
                }
            }
        } else {
            mono.withUnsafeBufferPointer { data[0].update(from: $0.baseAddress!, count: $0.count) }
        }
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: SoundSynthesis.sampleRate,
            AVNumberOfChannelsKey: channels,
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
