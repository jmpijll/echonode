/// Abstracts speech detection so the capture pipeline is testable without a
/// CoreML model and swappable if the VAD backend ever changes.
nonisolated protocol VoiceActivityDetecting: Sendable {
    /// Ranges (in 16 kHz sample indices, ascending) that contain speech.
    /// Empty means the recording is silence/noise only. `whisperMode`
    /// swaps in a far more permissive detection threshold, tuned against a
    /// real whispered recording, which a lower global default would not suit.
    func speechRanges(in samples: [Float], whisperMode: Bool) async throws -> [Range<Int>]
}

/// Optional startup preparation; inference remains demand-driven after a skip or failure.
nonisolated protocol VoiceActivityPreparing: Sendable {
    func prepare(whisperMode: Bool) async throws
}

/// Pure trimming decisions applied to VAD output.
nonisolated enum SpeechClipper {
    /// The span from the first detected speech to the last, clamped to the
    /// recording bounds — or `nil` when no speech was detected.
    ///
    /// Internal pauses are deliberately preserved: they carry the prosody the
    /// ASR engine uses for punctuation. Only leading and trailing silence is
    /// cut, which is what keeps accidental Fn taps from producing output.
    static func speechSpan(from ranges: [Range<Int>], totalSamples: Int) -> Range<Int>? {
        guard totalSamples > 0 else { return nil }
        let clamped = ranges
            .map { $0.clamped(to: 0 ..< totalSamples) }
            .filter { !$0.isEmpty }
        guard let first = clamped.min(by: { $0.lowerBound < $1.lowerBound }),
              let last = clamped.max(by: { $0.upperBound < $1.upperBound })
        else { return nil }
        return first.lowerBound ..< last.upperBound
    }
}
