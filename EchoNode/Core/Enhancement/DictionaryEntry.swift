import SwiftData

/// A personal-dictionary correction: what the ASR engine says vs. what the
/// user actually meant (e.g. a misheard name or piece of jargon). Either
/// added manually (Settings → Dictionary) or auto-learned from a short
/// Command Mode rewrite (`CorrectionHeuristic`).
@Model
final class DictionaryEntry {
    var phrase: String
    var correction: String
    /// `true` when this came from `DictionaryStore.learn(...)` rather than
    /// a manual add — lets the UI flag it for the user to review. Defaults
    /// to `false` for rows written before this field existed.
    var isLearned: Bool = false

    init(phrase: String, correction: String, isLearned: Bool = false) {
        self.phrase = phrase
        self.correction = correction
        self.isLearned = isLearned
    }
}
