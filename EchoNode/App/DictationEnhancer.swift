import Foundation

/// The shared tail of `DictationCoordinator`'s two transcription paths
/// (plain and streaming, v1.2): deterministic cleanup pipeline, then AI
/// polish, then build the outcome. Extracted out of `DictationCoordinator`
/// itself (M19) purely to stay under SwiftLint's file/type-length limits —
/// the same reasoning v1.2 already used to split off
/// `StreamingDictationController`/`CaptureOutcome.swift`, not a new pattern.
@MainActor
final class DictationEnhancer {
    private let dictionary: DictionaryStore
    private let snippets: SnippetStore
    private let appCategories: AppCategoryStore
    private let settings: SettingsStore
    private let polisher: FoundationModelsPolisher

    init(
        dictionary: DictionaryStore,
        snippets: SnippetStore,
        appCategories: AppCategoryStore,
        settings: SettingsStore,
        polisher: FoundationModelsPolisher
    ) {
        self.dictionary = dictionary
        self.snippets = snippets
        self.appCategories = appCategories
        self.settings = settings
        self.polisher = polisher
    }

    func enhanceAndPolish(
        _ transcript: Transcript,
        resolution: DictationResolution,
        duration: TimeInterval,
        engine: TranscriptionEngineKind
    ) async -> CaptureOutcome {
        let language = resolution.language
        let category = appCategories.category(forBundleID: resolution.bundleID)
        let enhancementLanguage = EnhancementLanguage.resolve(selected: language, detectedCode: transcript.detectedLanguageCode)
        let enhanced = EnhancementPipeline.process(
            transcript.text,
            dictionary: dictionary.allReplacements(),
            snippets: snippets.allReplacements(),
            language: enhancementLanguage,
            isCodeContext: category == .code
        )
        let languageHint = PolishPromptBuilder.languageHint(selected: language, detectedCode: transcript.detectedLanguageCode)
        let configuration = PolishPromptBuilder.Configuration(
            intensity: resolution.intensity,
            tone: settings.tone(for: category),
            languageHint: languageHint,
            standingInstruction: settings.standingInstruction
        )
        let polished = await polisher.polish(enhanced.text, context: resolution.fieldContext, configuration: configuration)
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
}
