import Foundation

/// Decides, from the recording's first second, whether the microphone is
/// delivering any signal at all (a muted, unplugged-but-still-selected or
/// dead device hands over all-zero or LSB-dither samples).
///
/// It measures each chunk's peak-to-peak span rather than its RMS: a stuck DC
/// offset, which some dead interfaces produce, has a large RMS but no span.
/// The state is latched one way: once any chunk carries a signal the input is
/// `heard` for the rest of the recording, so a noise-gated interface that
/// returns exact zeros between words can never raise the warning mid-dictation.
nonisolated struct SilentInputDetector: Equatable {
    /// Peak-to-peak span at or below which a chunk counts as silent: 1e-4 of
    /// full scale (-80 dBFS), about three LSBs of a 16-bit device.
    ///
    /// Digital silence has a span of exactly 0 and one LSB of 16-bit dither
    /// 6e-5. Silero VAD, at the normal 0.85 threshold and at whisper mode's
    /// 0.3, still finds speech in synthesized speech scaled down to -80 dBFS
    /// RMS (peak-to-peak 7e-4 to 1.5e-3, 7 to 15 times this value) and finds
    /// none at -90 dBFS. Anything the speech pipeline could still transcribe
    /// therefore clears this threshold with room to spare, and room noise sits
    /// above it too.
    static let silentSpan: Float = 1e-4

    /// How much silent audio must pass before the warning shows.
    static let gracePeriodSamples = Int(AudioTapProcessor.targetSampleRate)

    private enum Phase: Equatable {
        case measuring
        case silent
        case heard
    }

    private var phase = Phase.measuring
    private var silentSamples = 0

    /// True while the recording has produced nothing but silence for the
    /// whole grace period.
    var isSilent: Bool {
        phase == .silent
    }

    mutating func ingest(_ chunk: [Float]) {
        guard phase != .heard, let low = chunk.min(), let high = chunk.max() else { return }
        if high - low > Self.silentSpan {
            phase = .heard
            return
        }
        silentSamples += chunk.count
        if silentSamples >= Self.gracePeriodSamples {
            phase = .silent
        }
    }
}
