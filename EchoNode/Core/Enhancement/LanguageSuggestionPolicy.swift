import Foundation

/// A detected language the user's dictation was actually in, when that is
/// worth offering to switch to.
nonisolated struct LanguageSuggestion: Equatable {
    let language: DictationLanguage
}

/// Why a dictation did — or did not — produce a switch suggestion.
nonisolated enum LanguageSuggestionDecision: Equatable {
    case suggest(DictationLanguage)
    case none(Reason)

    /// Every gate a dictation has to pass. Kept explicit rather than collapsed
    /// into `nil` so the tests can pin which rule held, and so a future change
    /// to one rule can't silently make another stop working.
    nonisolated enum Reason: Equatable {
        /// The user chose "Don't suggest" (Settings → Dictation turns it back on).
        case turnedOff
        /// Auto-detect already picks the language per dictation.
        case autoDetect
        /// A per-app Language override governs this app, so changing the global
        /// setting would not change what this dictation actually used.
        case appLanguageOverride
        /// Too short to be sure — see `Configuration.minimumWords`.
        case tooFewWords
        case noLanguageDetected
        /// The recognizer has a favourite but is not sure enough — see
        /// `Configuration.minimumConfidence`.
        case lowConfidence
        /// The dictation was in the language already selected.
        case sameLanguage
        /// The Speech Engine that just ran cannot transcribe it (Apple Speech
        /// covers 33 locales; several of the picker's 25 are not among them).
        case unsupportedByEngine
        case notSpokenLanguage
        /// Cross-language dictation is on and this is the language it inserts.
        case translationTarget
        /// Already offered for this language within `Configuration.cooldown`.
        case suggestedRecently
    }

    /// The offer worth showing, if this decision is a positive one.
    var suggestion: LanguageSuggestion? {
        guard case let .suggest(language) = self else { return nil }
        return LanguageSuggestion(language: language)
    }
}

/// Decides whether a finished dictation should offer to switch the dictation
/// language, from values the caller has already resolved (selected language,
/// per-app override, engine support, translation setup, saved history of past
/// offers). Plain and pure — the clock and every threshold are values, so the
/// rules are testable without engines, defaults or a HUD.
///
/// The thresholds are measured, not guessed: running `NLLanguageRecognizer`
/// over five-word-plus sentences in English, Dutch, German, French and Spanish
/// included examples above 0.9 confidence, while ambiguous or very
/// short text fell well below — "open the door" 0.508, "meeting notes" 0.834,
/// "hello world" 0.308. Single words can still score high ("bitte" 0.962), so
/// a word floor is needed independently of the confidence floor.
nonisolated struct LanguageSuggestionPolicy {
    nonisolated struct Configuration: Equatable {
        /// Deliberately far above `TranscriptLanguageDetector.minimumConfidence`
        /// (0.5, enough to choose cleanup rules): a wrong switch suggestion
        /// costs the user a settings change, so this sits at the bottom of the
        /// measured range for real sentences.
        var minimumConfidence = 0.9
        /// Five words is where the measured sentences start being reliable;
        /// below that a name or a stock phrase is most of the dictation.
        var minimumWords = 5
        /// "At most once per language per day", as a rolling window so a
        /// suggestion can't come back twice in one evening's dictation.
        var cooldown: TimeInterval = 24 * 60 * 60
    }

    /// Everything one decision depends on, gathered by the caller.
    nonisolated struct Context {
        let transcript: String
        let selectedLanguage: DictationLanguage
        let hasLanguageOverride: Bool
        let hypothesis: TranscriptLanguageDetector.Hypothesis?
        let supportedLanguageCodes: Set<String>
        let spokenLanguageCodes: Set<String>?
        let isTranslationOn: Bool
        let translationTarget: DictationLanguage
        let isSuggestionEnabled: Bool
        let lastSuggestions: [String: Date]
        let now: Date
    }

    let configuration: Configuration

    init(configuration: Configuration = Configuration()) {
        self.configuration = configuration
    }

    func decision(for context: Context) -> LanguageSuggestionDecision {
        guard context.isSuggestionEnabled else { return .none(.turnedOff) }
        guard let selected = context.selectedLanguage.isoCode else { return .none(.autoDetect) }
        guard !context.hasLanguageOverride else { return .none(.appLanguageOverride) }
        guard Self.wordCount(in: context.transcript) >= configuration.minimumWords else { return .none(.tooFewWords) }
        guard let hypothesis = context.hypothesis else {
            return .none(.noLanguageDetected)
        }
        guard hypothesis.confidence >= configuration.minimumConfidence else { return .none(.lowConfidence) }
        let detected = hypothesis.languageCode
        guard detected != selected else { return .none(.sameLanguage) }
        if let reason = languageExclusion(detected, context: context) {
            return .none(reason)
        }
        // With cross-language dictation on, the source language is the one
        // selected (already excluded above) and the target is the language the
        // text is deliberately inserted in — suggesting either would undo the
        // setup the user chose. A third language still gets the offer.
        if context.isTranslationOn, detected == context.translationTarget.isoCode {
            return .none(.translationTarget)
        }
        if let last = context.lastSuggestions[detected], context.now.timeIntervalSince(last) < configuration.cooldown {
            return .none(.suggestedRecently)
        }
        return .suggest(DictationLanguage(isoCode: detected))
    }

    private func languageExclusion(_ code: String, context: Context) -> LanguageSuggestionDecision.Reason? {
        guard context.supportedLanguageCodes.contains(code) else { return .unsupportedByEngine }
        guard context.spokenLanguageCodes?.contains(code) ?? true else { return .notSpokenLanguage }
        return nil
    }

    /// Words, not tokens: punctuation-only fragments ("—", ".") don't count.
    private static func wordCount(in text: String) -> Int {
        text.split(whereSeparator: \.isWhitespace).filter { $0.contains(where: \.isLetter) }.count
    }
}
