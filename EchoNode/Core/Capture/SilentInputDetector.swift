import Foundation

/// Decides, from the recording's first second, whether the microphone is
/// delivering any signal at all (a muted, unplugged-but-still-selected or
/// dead device hands over all-zero or LSB-dither samples).
///
/// It is fed the device's own buffers, before any resampling: the converter's
/// start-up output has a span of its own even for a constant input, which would
/// read as signal. It measures a buffer's peak-to-peak span rather than its
/// RMS: a stuck DC offset, which some dead interfaces produce, has a large RMS
/// but no span.
/// The state is latched one way: once any buffer carries a signal the input is
/// `heard` for the rest of the recording, so a noise-gated interface that
/// returns exact zeros between words can never raise the warning mid-dictation.
nonisolated struct SilentInputDetector: Equatable {
    /// Peak-to-peak span at or below which a buffer counts as silent: 1e-4 of
    /// full scale (-80 dBFS), about three LSBs of a 16-bit device.
    ///
    /// Digital silence has a span of exactly 0 and one LSB of 16-bit dither
    /// 6e-5. Measured with Silero VAD on two synthesized speech clips scaled
    /// to a set RMS level: at both the normal 0.85 threshold and whisper
    /// mode's 0.3 it found speech down to -80 dBFS RMS (peak-to-peak 7e-4 and
    /// 1.4e-3, 7 to 14 times this value) and none at -90 dBFS. That is the
    /// evidence for the value; it is not a bound on every signal the speech
    /// pipeline might transcribe, and no real microphone recording was measured.
    static let silentSpan: Float = 1e-4

    /// How much silent audio must pass before the warning shows.
    static let gracePeriod: Double = 1

    private enum Phase: Equatable {
        case measuring
        case silent
        case heard
    }

    private var phase = Phase.measuring
    private var silentSeconds = 0.0

    /// True while the recording has produced nothing but silence for the
    /// whole grace period.
    var isSilent: Bool {
        phase == .silent
    }

    /// `span`: the buffer's highest sample minus its lowest, over all channels.
    /// `duration`: the buffer's length in seconds at the device's sample rate.
    mutating func ingest(span: Float, duration: Double) {
        guard phase != .heard else { return }
        if span > Self.silentSpan {
            phase = .heard
            return
        }
        silentSeconds += duration
        if silentSeconds >= Self.gracePeriod {
            phase = .silent
        }
    }
}
