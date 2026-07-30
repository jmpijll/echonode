import Foundation

/// M51's voice-lock feature — extracted out of `DictationCoordinator` for
/// the same file-length reasoning `LowConfidenceReviewGate`'s own doc
/// comment gives.
///
/// One behavior: `checkAndAwaitDecision` extracts the just-captured
/// dictation's speaker embedding, compares it to the enrolled one
/// (`VoiceLock.isMatch`), and — only on a mismatch — pauses insertion for
/// an explicit Insert/Discard choice, the same "soft warn, not a silent
/// hard block" shape `docs/M51-VOICELOCK-REPORT.md` recommends (the real
/// ~4% false-accept rate found there isn't zero, so a hard block would
/// occasionally lock out the real user's own voice variation). A no-op
/// (always inserts) whenever the toggle is off, nothing is enrolled yet,
/// or the models aren't loaded — voice lock is never the reason a
/// dictation silently fails to insert.
@MainActor final class VoiceLockGate {
    private let appState: AppState
    private let hud: HUDPanelController
    private let model: VoiceLockModel
    private let enrollment: VoiceEnrollmentStore

    init(appState: AppState, hud: HUDPanelController, model: VoiceLockModel, enrollment: VoiceEnrollmentStore) {
        self.appState = appState
        self.hud = hud
        self.model = model
        self.enrollment = enrollment
    }

    /// Same timeout/fail-safe reasoning as `LowConfidenceReviewGate
    /// .reviewTimeout` — Discard (not Insert) on timeout, since an
    /// unresolved voice-mismatch is safer held back than silently inserted.
    private static let reviewTimeout: Double = 20

    /// `true` if this dictation's voice doesn't match the enrolled speaker
    /// closely enough — `nil`/`false` (never triggers review) whenever
    /// verification can't run at all (not enabled, nothing enrolled, or
    /// the diarizer models aren't ready), per this type's own doc comment.
    ///
    /// `samples` should be the VAD-trimmed audio when the caller has it,
    /// not the raw untrimmed recording — a harness spike (M60,
    /// `Tools/ValidationHarness`'s `voicelock-silence` mode) found real
    /// leading/trailing silence measurably corrupts the speaker embedding,
    /// enough to risk a false reject on a real user's own voice. `async`
    /// because extraction runs on `VoiceLockDiarizer`'s own actor, off the
    /// main thread (M60) — `DiarizerManager.extractSpeakerEmbedding` is a
    /// genuinely synchronous CoreML call that would otherwise stall the
    /// app for the whole extraction.
    func isMismatch(samples: [Float]) async -> Bool {
        guard let enrolledEmbedding = enrollment.embedding,
              let capturedEmbedding = await model.embedding(from: samples)
        else {
            return false
        }
        let distance = VoiceLock.distance(enrolledEmbedding, capturedEmbedding)
        return !VoiceLock.isMatch(distance: distance)
    }

    /// Pauses before insertion, showing a preview of what would be
    /// inserted, and waits for an explicit Insert Anyway/Discard choice (or
    /// the timeout above). Returns `true` to insert, `false` to discard.
    ///
    /// Same non-activating-`NSPanel` constraint and reasoning as
    /// `LowConfidenceReviewGate.awaitDecision`'s doc comment — mouse-only
    /// buttons, no keyboard shortcut, to avoid breaking
    /// `InsertionService`'s clipboard-paste fallback while this waits.
    func awaitDecision(for capture: CapturedDictation) async -> Bool {
        appState.voiceMismatchTranscript = capture.transcript
        appState.transition(to: .reviewingVoiceMismatch)
        hud.showReview()
        defer {
            appState.reviewDecisionHandler = nil
            appState.voiceMismatchTranscript = ""
        }
        return await ReviewDecisionAwaiter.awaitDecision(appState: appState, timeout: Self.reviewTimeout)
    }
}
