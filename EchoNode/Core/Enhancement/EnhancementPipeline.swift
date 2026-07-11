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
/// entirely on its own.
nonisolated enum EnhancementPipeline {
    static func process(_ rawTranscript: String, dictionary: [PhraseReplacement], snippets: [PhraseReplacement]) -> EnhancementResult {
        var text = rawTranscript
        text = SelfCorrectionResolver.resolve(text)
        text = FillerWordRemover.remove(from: text)

        let enterExtraction = EnterCommandDetector.extract(from: text)
        text = enterExtraction.text

        text = PhraseReplacer.apply(dictionary, to: text)
        text = PhraseReplacer.apply(snippets, to: text)
        text = TextNormalizer.normalize(text)
        text = ListFormatter.format(text)

        return EnhancementResult(text: text, shouldPressEnter: enterExtraction.shouldPressEnter)
    }
}
