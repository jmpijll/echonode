/// A per-category polish policy. Keep my words copy-edits; explicit tones reword.
nonisolated enum ToneStyle: String, CaseIterable {
    case keepMyWords
    case formal
    case casual
    case veryCasual
    case excited
    case literal

    var displayName: String {
        switch self {
        case .keepMyWords: String(localized: "Keep my words")
        case .formal: String(localized: "Formal")
        case .casual: String(localized: "Casual")
        case .veryCasual: String(localized: "Very Casual")
        case .excited: String(localized: "Excited")
        case .literal: String(localized: "Literal")
        }
    }

    /// Embedded in the model instructions, not shown to the user.
    var promptDescription: String {
        switch self {
        case .keepMyWords: "copy-edit only, preserving the speaker's words"
        case .formal: "formal and professional"
        case .casual: "casual and conversational"
        case .veryCasual: "very casual, like texting a friend"
        case .excited: "upbeat and enthusiastic"
        case .literal: "precise and literal — preserve exact wording, casing, and technical terms with no embellishment or paraphrasing"
        }
    }
}
