/// Shared VAD-trimming logic for anything that turns raw capture samples
/// into speech-only samples — used by both `DictationCoordinator` and
/// `CommandModeCoordinator`.
nonisolated enum SpeechTrimming {
    /// Below this, trimmed speech is too short for either ASR engine to
    /// process meaningfully (Parakeet requires 300ms) — treat it as silence
    /// rather than surfacing a raw model error for an accidental tap.
    static let minimumTranscribableSamples = Int(0.3 * AudioTapProcessor.targetSampleRate)

    /// The speech-only samples per VAD, or `nil` for a pure-silence recording.
    static func trimmedSpeech(in samples: [Float], using vad: any VoiceActivityDetecting) async -> [Float]? {
        do {
            let ranges = try await vad.speechRanges(in: samples)
            guard let span = SpeechClipper.speechSpan(from: ranges, totalSamples: samples.count) else {
                return nil
            }
            return Array(samples[span])
        } catch {
            // Fail open: captured audio must never be lost to a missing or
            // broken VAD model (e.g. first-run download while offline).
            Log.audio.warning("VAD unavailable, keeping untrimmed audio: \(error.localizedDescription, privacy: .public)")
            return samples.isEmpty ? nil : samples
        }
    }
}
