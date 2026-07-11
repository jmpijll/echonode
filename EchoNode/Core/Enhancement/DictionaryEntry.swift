import SwiftData

/// A manual personal-dictionary correction: what the ASR engine says vs.
/// what the user actually meant (e.g. a misheard name or piece of jargon).
///
/// Manual entries only for v1 — auto-learning from in-app corrections needs
/// Command Mode (M7) to observe what the user edits after insertion.
@Model
final class DictionaryEntry {
    var phrase: String
    var correction: String

    init(phrase: String, correction: String) {
        self.phrase = phrase
        self.correction = correction
    }
}
