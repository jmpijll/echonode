import Foundation

/// `DictationCoordinator`'s insert-decision combinator — split into an
/// extension purely to stay under the file-length ceiling, the same
/// reasoning `DictationCoordinator+History.swift`'s own doc comment gives.
extension DictationCoordinator {
    /// Chains the two independent "pause before inserting" gates (M49's
    /// low-confidence review, M51's voice-lock review) into one decision.
    /// Voice lock runs first — "is this even the right person" is a more
    /// fundamental question than "was the transcript uncertain" — and
    /// whenever it actually shows a review (a real mismatch, not just the
    /// toggle being on), *its* decision is final for this dictation: the
    /// confidence check never runs afterward, on either outcome. Two
    /// review prompts back to back for one dictation was never the intent
    /// (`AppPhase`'s own transition table has no path from
    /// `.reviewingVoiceMismatch` to `.reviewingLowConfidence` —
    /// `AppPhaseTests.voiceMismatchReviewAndLowConfidenceReviewDoNotCrossOver`
    /// — a real bug found in the M57 review: an earlier version of this
    /// method only skipped the confidence check on Discard, so choosing
    /// Insert Anyway on a voice mismatch could still attempt a second,
    /// illegal phase transition — silently rejected by `AppState
    /// .transition`, leaving `RecordingHUDView` stuck rendering the
    /// now-cleared voice-mismatch panel instead of the confidence-review
    /// content the user was actually being asked to decide on).
    func resolveShouldInsert(capture: CapturedDictation, samples: [Float], hasLowConfidence: Bool) async -> Bool {
        if settings.voiceLockEnabled, await voiceLockGate.isMismatch(samples: samples) {
            return await voiceLockGate.awaitDecision(for: capture)
        }
        if settings.uncertainWordsMode == .reviewBeforeInserting, hasLowConfidence {
            return await confidenceReviewGate.awaitDecision(for: capture)
        }
        return true
    }
}
