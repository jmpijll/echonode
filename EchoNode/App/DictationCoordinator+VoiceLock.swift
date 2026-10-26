import Foundation

/// `DictationCoordinator`'s insert-decision combinator.
extension DictationCoordinator {
    /// Chains the two independent "pause before inserting" gates (the
    /// low-confidence review and the voice-lock review) into one decision.
    /// Voice lock runs first — "is this even the right person" is a more
    /// fundamental question than "was the transcript uncertain" — and
    /// whenever it actually shows a review (a real mismatch, not just the
    /// toggle being on), *its* decision is final for this dictation: the
    /// confidence check never runs afterward, on either outcome. Two
    /// review prompts back to back for one dictation was never the intent
    /// (`AppPhase`'s own transition table has no path from
    /// `.reviewingVoiceMismatch` to `.reviewingLowConfidence` —
    /// `AppPhaseTests.voiceMismatchReviewAndLowConfidenceReviewDoNotCrossOver`
    /// — so the confidence check must be skipped on Insert Anyway too, not
    /// just Discard; otherwise the illegal transition is silently rejected
    /// by `AppState.transition` and `RecordingHUDView` stays stuck on the
    /// cleared voice-mismatch panel).
    func resolveShouldInsert(capture: CapturedDictation, samples: [Float], hasLowConfidence: Bool) async -> Bool {
        if settings.voiceLockEnabled, await voiceLockGate.isMismatch(samples: samples) {
            return await voiceLockGate.awaitDecision(for: capture)
        }
        if settings.uncertainWordsMode.reviewsBeforeInserting, hasLowConfidence {
            return await confidenceReviewGate.awaitDecision(for: capture)
        }
        return true
    }
}
