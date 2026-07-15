/// Which language's cue words a rule-pipeline stage should match against
/// (M12) — resolved once per dictation and threaded through every
/// language-aware stage (filler words, self-correction cues, the "press
/// enter" command, list ordinals).
nonisolated enum EnhancementLanguage: Equatable {
    case english
    case dutch
    /// No reliable signal — the out-of-the-box default (Parakeet, which
    /// never reports a detected language, combined with Auto-detect).
    /// Matches against both English and Dutch cue lists rather than
    /// silently defaulting to English-only, since those are the two
    /// languages this app actually ships a UI translation for.
    case unknown
    /// An explicitly selected language other than English or Dutch. There
    /// is no verified cue-word table for it, and blindly reusing the
    /// English/Dutch ones risks corrupting real words in that language
    /// (e.g. "um" is a common German preposition/conjunction) — these
    /// stages are skipped entirely for it rather than guessing.
    case other

    /// Resolves the best available signal: an explicit language selection
    /// first (already includes any per-app override, resolved by the
    /// caller), then what the ASR engine itself detected, then `.unknown`.
    /// Mirrors `PolishPromptBuilder.languageHint`'s resolution order.
    static func resolve(selected: DictationLanguage, detectedCode: String?) -> EnhancementLanguage {
        let code = selected.isoCode ?? detectedCode
        return switch code {
        case nil: .unknown
        case "en": .english
        case "nl": .dutch
        default: .other
        }
    }
}
