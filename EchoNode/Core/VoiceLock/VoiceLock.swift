import FluidAudio
import Foundation

/// Pure speaker-verification decision logic (M51, "voice lock") — kept
/// separate from `VoiceLockModel`/`VoiceLockGate` so it's unit-testable
/// without a loaded CoreML diarizer, the same split `ConfidenceHighlighter`
/// already established for its own threshold logic.
nonisolated enum VoiceLock {
    /// Below this cosine distance, a dictation's voice is treated as a
    /// match for the enrolled speaker. Chosen from `docs/M51-VOICELOCK-
    /// REPORT.md`'s real-FLEURS-speech validation (round 2, not the
    /// cleaner-but-optimistic synthetic round 1): at 0.5, real speech
    /// showed ~0% false-reject (the enrolled user's own voice correctly
    /// recognized) and ~4% false-accept (a different real voice let
    /// through) — the best available balance found there, not a perfect
    /// cutoff. A stricter threshold trades a higher false-reject rate
    /// (locks out the real user more often) for a lower false-accept rate,
    /// and vice versa; 0.5 was chosen because false-reject is the more
    /// user-hostile failure (a real dictation refused for no visible
    /// reason) and it's already ~0% right at this value.
    static let matchThreshold: Float = 0.5

    /// `true` when `distance` is close enough to the enrolled speaker's
    /// embedding to treat this dictation as genuinely theirs.
    static func isMatch(distance: Float) -> Bool {
        distance <= matchThreshold
    }

    /// Cosine distance between two embeddings — delegates to FluidAudio's
    /// own `SpeakerUtilities.cosineDistance`, the exact function this
    /// app's diarizer-adjacent code already uses, rather than
    /// reimplementing it.
    static func distance(_ first: [Float], _ second: [Float]) -> Float {
        SpeakerUtilities.cosineDistance(first, second)
    }
}
