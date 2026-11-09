import Foundation

extension DictationEnhancer {
    func makeRecordingPolish(intensity: CleanupIntensity, bundleID: String?) -> RecordingPolish? {
        // Other tones can deliberately rewrite across sentences. Translation
        // also needs the whole cleaned block. Keep their existing path.
        guard !settings.crossLanguageTranslationEnabled, intensity != .off,
              settings.tone(for: appCategories.category(forBundleID: bundleID)) == .keepMyWords,
              polisher.isAvailable else { return nil }
        return RecordingPolish(polisher: polisher)
    }

    func prepareRecordingPolish(
        _ cache: RecordingPolish, transcript: Transcript, resolution: DictationResolution
    ) {
        guard !settings.crossLanguageTranslationEnabled else { return }
        let category = appCategories.category(forBundleID: resolution.bundleID)
        guard settings.tone(for: category) == .keepMyWords else { return }
        let language = EnhancementLanguage.resolve(selected: resolution.language, detectedCode: transcript.detectedLanguageCode)
        let cleaned = EnhancementPipeline.process(
            transcript.text, dictionary: dictionary.allReplacements(), snippets: snippets.allReplacements(),
            language: language, isCodeContext: category == .code
        )
        let configuration = PolishPromptBuilder.Configuration(
            intensity: resolution.intensity, tone: settings.tone(for: category),
            languageHint: PolishPromptBuilder.languageHint(selected: resolution.language, detectedCode: transcript.detectedLanguageCode),
            standingInstruction: settings.standingInstruction
        )
        cache.offer(cleaned.text, configuration: configuration, fieldContext: resolution.fieldContext)
    }
}
