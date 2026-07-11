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
/// Kept free of any event-tap or UI concerns so the hold/toggle semantics
/// are unit-testable: push-to-talk begins on down and ends on up; toggle
/// flips on down and ignores up. Edges that would not change anything
/// (e.g. a repeated down while already recording) map to `nil`.
nonisolated enum HotkeyIntentMapper {
    static func intent(for edge: HotkeyEdge, mode: HotkeyMode, isDictating: Bool) -> DictationIntent? {
        switch (mode, edge) {
        case (.pushToTalk, .down):
            isDictating ? nil : .begin
        case (.pushToTalk, .up):
            isDictating ? .end : nil
        case (.toggle, .down):
            isDictating ? .end : .begin
        case (.toggle, .up):
            nil
        }
    }
}
