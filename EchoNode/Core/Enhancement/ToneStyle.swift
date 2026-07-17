/// A writing tone the AI polish (M6) can target, assigned per `AppCategory`.
/// `.literal` (M24) is the default for the `.code` category — see
/// `SettingsStore.tone(for:)` — since none of the other four tones fit
/// dictated identifiers/code: they all imply some amount of rewording,
/// which corrupts exact variable/function names the same way sentence
/// casing and terminal punctuation do (see `EnhancementPipeline`'s
/// `isCodeContext` parameter).
nonisolated enum ToneStyle: String, CaseIterable {
    case formal
    case casual
    case veryCasual
    case excited
    case literal

    var displayName: String {
        switch self {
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
        case .formal: "formal and professional"
        case .casual: "casual and conversational"
        case .veryCasual: "very casual, like texting a friend"
        case .excited: "upbeat and enthusiastic"
        case .literal: "precise and literal — preserve exact wording, casing, and technical terms with no embellishment or paraphrasing"
        }
    }
}
