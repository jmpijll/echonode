import Foundation

/// A hotkey's physical transition: pressed down or released.
nonisolated enum HotkeyEdge {
    case down
    case up
}

/// What the user asked the dictation pipeline to do via a hotkey.
nonisolated enum DictationIntent {
    case begin
    case end
}

/// Pure mapping from hotkey edges to dictation intents.
///
/// Kept free of any event-tap or UI concerns so the hold/toggle/hybrid
/// semantics are unit-testable: push-to-talk begins on down and ends on up;
/// toggle flips on down and ignores up; hybrid (M32) begins on down like
/// toggle, then on up either ends (a long-enough hold, like push-to-talk) or
/// does nothing (a brief tap, leaving it running until the next down flips
/// it off — same as toggle's own down-while-dictating case). Edges that
/// would not change anything (e.g. a repeated down while already recording)
/// map to `nil`.
nonisolated enum HotkeyIntentMapper {
    /// How long a hybrid-mode press must be held before it counts as
    /// push-to-talk rather than a toggle tap. Matches VoiceInk's own shipped
    /// threshold for the identical behavior (PR #579, confirmed against its
    /// merged diff) — kept fixed, not user-configurable, the same call
    /// VoiceInk made when a request to expose it as a setting (issue #444)
    /// was closed as addressed by shipping this fixed-threshold mode instead.
    static let hybridHoldThreshold: TimeInterval = 0.5

    /// - Parameter heldDuration: elapsed time since the matching `.down`,
    ///   only meaningful for a hybrid-mode `.up` edge; ignored otherwise.
    static func intent(
        for edge: HotkeyEdge,
        mode: HotkeyMode,
        isDictating: Bool,
        heldDuration: TimeInterval = 0
    ) -> DictationIntent? {
        switch (mode, edge) {
        case (.pushToTalk, .down):
            isDictating ? nil : .begin
        case (.pushToTalk, .up):
            isDictating ? .end : nil
        case (.toggle, .down):
            isDictating ? .end : .begin
        case (.toggle, .up):
            nil
        case (.hybrid, .down):
            isDictating ? .end : .begin
        case (.hybrid, .up):
            (isDictating && heldDuration >= hybridHoldThreshold) ? .end : nil
        }
    }
}
