import Foundation

/// The shared tail of `DictationCoordinator`'s two transcription paths
/// (plain and streaming): deterministic cleanup pipeline, then AI polish,
/// then build the outcome.
@MainActor
final class DictationEnhancer {
    let dictionary: DictionaryStore
    let snippets: SnippetStore
    let appCategories: AppCategoryStore
    let settings: SettingsStore
    let polisher: any DictationPolishing
    private let translator: any DictationTranslating

    init(
        dictionary: DictionaryStore,
        snippets: SnippetStore,
        appCategories: AppCategoryStore,
        settings: SettingsStore,
        polisher: any DictationPolishing,
        translator: any DictationTranslating
    ) {
        self.dictionary = dictionary
        self.snippets = snippets
        self.appCategories = appCategories
        self.settings = settings
        self.polisher = polisher
        self.translator = translator
    }

    func enhanceAndPolish(
        _ transcript: Transcript,
        resolution: DictationResolution,
        duration: TimeInterval,
        engine: TranscriptionEngineKind,
        recordingPolish: RecordingPolish? = nil
    ) async -> CaptureOutcome {
        let language = resolution.language
        let category = appCategories.category(forBundleID: resolution.bundleID)
        let enhancementLanguage = EnhancementLanguage.resolve(selected: language, detectedCode: transcript.detectedLanguageCode)
        #if DEBUG
            let cleanupInterval = LatencySignposts.begin(.cleanup)
        #endif
        let enhanced = EnhancementPipeline.process(
            transcript.text,
            dictionary: dictionary.allReplacements(),
            snippets: snippets.allReplacements(),
            language: enhancementLanguage,
            isCodeContext: category == .code
        )
        #if DEBUG
            LatencySignposts.end(.cleanup, cleanupInterval)
        #endif
        // Translation runs on the *cleaned* text (filler words/self-
        // corrections already handled) but *before* AI polish — polish
        // needs to see, and preserve, the language the text will actually
        // be inserted in, not the one it started as. `sourceLanguage`
        // stays `nil` (skip translation entirely) for `.unknown`/`.other`,
        // same as `EnhancementPipeline`'s own no-reliable-signal precedent
        // — never guess a source language to translate from.
        var textToPolish = enhanced.text
        var polishLanguage = language
        // Read once: the target must not change under the awaited
        // translation, or the result could be labelled with a language it
        // wasn't translated into.
        let targetLanguage = settings.crossLanguageTargetLanguage
        if settings.crossLanguageTranslationEnabled,
           let sourceCode = enhancementLanguage.isoCode,
           let targetCode = targetLanguage.isoCode,
           sourceCode != targetCode {
            (textToPolish, polishLanguage) = await Self.translatedForPolish(
                enhanced.text, language: language, from: sourceCode, to: targetLanguage, using: translator
            )
        }
        let languageHint = PolishPromptBuilder.languageHint(selected: polishLanguage, detectedCode: transcript.detectedLanguageCode)
        let configuration = PolishPromptBuilder.Configuration(
            intensity: resolution.intensity,
            tone: settings.tone(for: category),
            languageHint: languageHint,
            standingInstruction: settings.standingInstruction
        )
        // The field is read here, right before polish, and only for the text that
        // will really be polished: nothing for an empty or failed transcript, for
        // text cleanup reduced to nothing, or when the model has gone away.
        let attemptsPolish = PolishPromptBuilder.shouldAttempt(
            isAvailable: polisher.isAvailable, intensity: resolution.intensity, text: textToPolish
        )
        #if DEBUG
            let polishInterval = LatencySignposts.begin(.polish)
        #endif
        let context = attemptsPolish ? resolution.fieldContext?() : nil
        let polished = await polishPrepared(
            textToPolish, context: context, configuration: configuration, recordingPolish: recordingPolish
        )
        #if DEBUG
            LatencySignposts.end(.polish, polishInterval)
        #endif
        return .transcribed(
            CapturedDictation(
                transcript: polished,
                rawTranscript: transcript.text,
                duration: duration,
                shouldPressEnter: enhanced.shouldPressEnter,
                engine: engine,
                tokenTimings: transcript.tokenTimings
            )
        )
    }

    private func polishPrepared(
        _ text: String, context: String?, configuration: PolishPromptBuilder.Configuration, recordingPolish: RecordingPolish?
    ) async -> String {
        if let recordingPolish, !settings.crossLanguageTranslationEnabled {
            return await recordingPolish.finish(text, context: context, configuration: configuration)
        }
        recordingPolish?.cancel()
        return await PolishChunks.polish(text, tone: configuration.tone) { input, first in
            await self.polisher.polish(input, context: first ? context : nil, configuration: configuration)
        }
    }

    /// Translates `text` into `target` and returns it with the language it is
    /// actually in afterwards — `target` on success, the original `language`
    /// when translation failed and the text is still the untranslated source.
    static func translatedForPolish(
        _ text: String,
        language: DictationLanguage,
        from sourceCode: String,
        to target: DictationLanguage,
        using translator: any DictationTranslating
    ) async -> (text: String, language: DictationLanguage) {
        guard let targetCode = target.isoCode,
              let translated = await translator.translate(text, from: sourceCode, to: targetCode)
        else {
            return (text, language)
        }
        return (translated, target)
    }
}
