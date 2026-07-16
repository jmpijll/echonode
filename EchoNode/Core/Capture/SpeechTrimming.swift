import Foundation

/// Shared VAD-trimming logic for anything that turns raw capture samples
/// into speech-only samples — used by both `DictationCoordinator` and
/// `CommandModeCoordinator`.
nonisolated enum SpeechTrimming {
    /// Below this, trimmed speech is too short for either ASR engine to
    /// process meaningfully (Parakeet requires 300ms) — treat it as silence
    /// rather than surfacing a raw model error for an accidental tap.
    static let minimumTranscribableSamples = Int(0.3 * AudioTapProcessor.targetSampleRate)

    /// A recording running this long almost certainly means the hotkey was
    /// left engaged by accident (a stuck key, a forgotten toggle-mode
    /// recording) rather than genuine continuous speech — both coordinators
    /// auto-stop at this point rather than let `AudioTapProcessor`'s
    /// in-memory sample buffer grow without bound. Matches Wispr Flow's own
    /// dictation-length cap (20 minutes, as of mid-2026).
    static let maximumRecordingDuration: TimeInterval = 20 * 60

    /// The speech-only samples per VAD, or `nil` for a pure-silence recording.
    /// `whisperMode` (M20) trades false-positive resistance for the ability
    /// to detect genuinely whispered speech — see `SileroVoiceActivityDetector`.
    static func trimmedSpeech(in samples: [Float], using vad: any VoiceActivityDetecting, whisperMode: Bool) async -> [Float]? {
        do {
            let ranges = try await vad.speechRanges(in: samples, whisperMode: whisperMode)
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
