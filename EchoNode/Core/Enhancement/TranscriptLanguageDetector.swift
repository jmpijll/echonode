import NaturalLanguage

/// A free, engine-agnostic detected-language signal (M36) — runs on the
/// finished transcript's own text via Apple's `NaturalLanguage` framework,
/// independent of which ASR engine produced it. Closes the "no auto-detect
/// at all" gap for Parakeet/Apple Speech and, being the same one mechanism
/// for every engine, also supersedes Whisper's/Nemotron's own per-engine
/// detected-language signal for this purpose rather than running alongside
/// it — see `docs/RESEARCH.md`'s M33 entry: tested live against 5 real
/// English/Dutch transcripts (including short, disfluent ones), 98-100%
/// confidence, correct every time.
nonisolated enum TranscriptLanguageDetector {
    /// Below this, the signal is treated as "no real evidence" rather than
    /// risking a wrong language assertion on ambiguous or very short text —
    /// picked with real headroom under this session's own measured range
    /// (98-100%), not as a strict line right at the observed floor.
    static let minimumConfidence = 0.5

    /// Returns an ISO 639-1 code (matching `Transcript.detectedLanguageCode`
    /// and `DictationLanguage.isoCode`'s existing format) or `nil` if the
    /// text is empty or the recognizer isn't confident enough to trust.
    static func detect(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(trimmed)
        guard let dominant = recognizer.dominantLanguage else { return nil }
        let confidence = recognizer.languageHypotheses(withMaximum: 1)[dominant] ?? 0
        guard confidence >= minimumConfidence else { return nil }
        return dominant.rawValue
    }
}
