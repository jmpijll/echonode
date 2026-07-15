/// Output of the enhancement pipeline: the cleaned transcript, plus whether
/// the user spoke the "press enter" command.
nonisolated struct EnhancementResult: Equatable {
    let text: String
    let shouldPressEnter: Bool
}

/// Composes the deterministic cleanup stages into one pipeline: self-correction
/// resolution, filler removal, the "press enter" command, personal dictionary
/// and voice snippet replacement, then final normalization.
///
/// This is the always-available fallback the AI polish pass (M6) degrades to
/// when Apple Intelligence is unavailable — it must produce a sensible result
/// entirely on its own. `language` (M12) is resolved once by the caller
/// (`EnhancementLanguage.resolve(selected:detectedCode:)`) and threaded
/// through every language-aware stage.
nonisolated enum EnhancementPipeline {
    static func process(
        _ rawTranscript: String, dictionary: [PhraseReplacement], snippets: [PhraseReplacement], language: EnhancementLanguage
    ) -> EnhancementResult {
        var text = rawTranscript
        text = SelfCorrectionResolver.resolve(text, language: language)
        text = FillerWordRemover.remove(from: text, language: language)

        let enterExtraction = EnterCommandDetector.extract(from: text, language: language)
        text = enterExtraction.text

        text = PhraseReplacer.apply(dictionary, to: text)
        text = PhraseReplacer.apply(snippets, to: text)
        text = TextNormalizer.normalize(text)
        text = ListFormatter.format(text, language: language)

        return EnhancementResult(text: text, shouldPressEnter: enterExtraction.shouldPressEnter)
    }
}
