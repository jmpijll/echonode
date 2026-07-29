/// Which language's cue words a rule-pipeline stage should match against
/// (M12) — resolved once per dictation and threaded through every
/// language-aware stage (filler words, self-correction cues, the "press
/// enter" command, list ordinals).
nonisolated enum EnhancementLanguage: Equatable {
    case english
    case dutch
    /// German/French/Spanish cue-word tables (M21) — conservative,
    /// research-backed lists deliberately built to avoid known false-positive
    /// classes (e.g. German "um" is a preposition, not a filler word, so it's
    /// excluded from `FillerWordRemover`'s German list). **Not yet verified
    /// by a native speaker of any of the three** — see `docs/HANDOFF.md`'s
    /// M21 entry. Flagged for real-world correction via beta-tester reports,
    /// the same "verification comes later" precedent M15's unverified
    /// hardware paths already established for this codebase.
    case german
    case french
    case spanish
    /// No reliable signal — the out-of-the-box default (Parakeet, which
    /// never reports a detected language, combined with Auto-detect).
    /// Matches against both English and Dutch cue lists rather than
    /// silently defaulting to English-only, since those are the two
    /// languages this app actually ships a UI translation for. Deliberately
    /// NOT extended to German/French/Spanish (M21) even though those now
    /// have real cue tables — this case models "no signal at all," and
    /// widening the guess pool would only raise false-positive risk for a
    /// state that already has no evidence to narrow on.
    case unknown
    /// An explicitly selected (or detected) language with no cue-word table
    /// at all. Blindly reusing another language's list risks corrupting real
    /// words in this one — these stages are skipped entirely for it rather
    /// than guessing.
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
        case "de": .german
        case "fr": .french
        case "es": .spanish
        default: .other
        }
    }

    /// The ISO 639-1 code for a known case, `nil` for `.unknown`/`.other` —
    /// the inverse of `resolve`'s known-language branches. M54: cross-
    /// language translation needs a real source-language code to hand
    /// `Translation`; a dictation with no reliable language signal skips
    /// translation entirely rather than guessing, same "no signal, skip
    /// the stage" precedent `EnhancementPipeline` itself already sets for
    /// `.unknown`/`.other`.
    var isoCode: String? {
        switch self {
        case .english: "en"
        case .dutch: "nl"
        case .german: "de"
        case .french: "fr"
        case .spanish: "es"
        case .unknown, .other: nil
        }
    }
}
