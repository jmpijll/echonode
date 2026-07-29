import Foundation

/// `DictationCoordinator`'s insert-decision combinator — split into an
/// extension purely to stay under the file-length ceiling, the same
/// reasoning `DictationCoordinator+History.swift`'s own doc comment gives.
extension DictationCoordinator {
    /// Chains the two independent "pause before inserting" gates (M49's
    /// low-confidence review, M51's voice-lock review) into one decision.
    /// Voice lock runs first — "is this even the right person" is a more
    /// fundamental question than "was the transcript uncertain" — so a
    /// voice-mismatch Discard skips the confidence check entirely rather
    /// than showing two separate review prompts back to back for one
    /// dictation.
    func resolveShouldInsert(capture: CapturedDictation, samples: [Float], hasLowConfidence: Bool) async -> Bool {
        if settings.voiceLockEnabled, voiceLockGate.isMismatch(samples: samples) {
            guard await voiceLockGate.awaitDecision(for: capture) else { return false }
        }
        if settings.reviewLowConfidenceBeforeInsertEnabled, hasLowConfidence {
            return await confidenceReviewGate.awaitDecision(for: capture)
        }
        return true
    }
}
