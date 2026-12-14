import Foundation

/// `DictationCoordinator`'s "Dictate in German?" offer after an
/// insertion: whether to make one, and where it fits among the pill's other
/// post-insertion content.
extension DictationCoordinator {
    /// Shows the pill's post-insertion content in priority order: what went
    /// wrong with the insertion, then "Undo cleanup", then the language
    /// suggestion. A suggestion waits behind the other two rather than
    /// replacing them — the undo button is about the text just inserted and
    /// has a fixed window, and a flash says the text went somewhere
    /// unexpected. Both hand the pill over once they are done.
    func presentPostInsertion(undo: PendingCleanupUndo?, flash: HUDFlash?, suggestion: LanguageSuggestion?) {
        let showSuggestion: (() -> Void)? = suggestion.map { suggestion in
            { [weak self] in self?.languageSuggestion.offer(suggestion) }
        }
        let showUndoOrSuggestion: (() -> Void)? = if let undo {
            { [weak self] in self?.cleanupUndo.offer(undo, then: showSuggestion) }
        } else {
            showSuggestion
        }
        if let flash, flash.isProblem {
            hud.flash(flash, then: showUndoOrSuggestion)
        } else if let undo {
            cleanupUndo.offer(undo, then: showSuggestion)
        } else if let flash {
            hud.flash(flash, then: showSuggestion)
        } else {
            showSuggestion?()
        }
    }

    /// Whether this dictation should end with a switch offer, and for which
    /// language. Only a dictation that actually reached the field is
    /// considered — an insertion that failed already says so — and the
    /// decision itself belongs to `LanguageSuggestionPolicy`, which gets the
    /// engine's real language support and everything else already resolved.
    func makeLanguageSuggestion(
        for capture: CapturedDictation, bundleID: String?, url: String?, delivered: Bool
    ) async -> LanguageSuggestion? {
        guard delivered else { return nil }
        let supported = await EngineLanguageSupport.codes(for: capture.engine)
        return LanguageSuggestionPolicy().decision(for: LanguageSuggestionPolicy.Context(
            transcript: capture.rawTranscript,
            selectedLanguage: settings.dictationLanguage,
            hasLanguageOverride: appOverrides.hasLanguageOverride(forBundleID: bundleID, url: url),
            hypothesis: TranscriptLanguageDetector.hypothesis(capture.rawTranscript),
            supportedLanguageCodes: supported,
            spokenLanguageCodes: settings.spokenLanguageCodes.map(Set.init),
            isTranslationOn: settings.crossLanguageTranslationEnabled,
            translationTarget: settings.crossLanguageTargetLanguage,
            isSuggestionEnabled: settings.languageSuggestionEnabled,
            lastSuggestions: settings.lastLanguageSuggestionDates,
            now: Date()
        )).suggestion
    }
}
