import NaturalLanguage

/// A free, engine-agnostic detected-language signal — runs on the
/// finished transcript's own text via Apple's `NaturalLanguage` framework,
/// independent of which ASR engine produced it. Closes the "no auto-detect
/// at all" gap for Parakeet/Apple Speech and, being the same one mechanism
/// for every engine, also supersedes Whisper's/Nemotron's own per-engine
/// detected-language signal for this purpose rather than running alongside
/// it.
nonisolated enum TranscriptLanguageDetector {
    /// Below this, the signal is treated as "no real evidence" rather than
    /// risking a wrong language assertion on ambiguous or very short text —
    /// picked with real headroom under this session's own measured range
    /// (98-100%), not as a strict line right at the observed floor.
    static let minimumConfidence = 0.5

    /// The recognizer's best guess and how sure it is, before any threshold
    /// is applied — for callers that need more than `detect`'s yes/no (the
    /// language suggestion gates on a much higher confidence than general
    /// detection does).
    nonisolated struct Hypothesis: Equatable {
        let languageCode: String
        let confidence: Double
    }

    /// The dominant language and its confidence, or `nil` for empty text.
    static func hypothesis(_ text: String) -> Hypothesis? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(trimmed)
        guard let dominant = recognizer.dominantLanguage else { return nil }
        let confidence = recognizer.languageHypotheses(withMaximum: 1)[dominant] ?? 0
        return Hypothesis(languageCode: dominant.rawValue, confidence: confidence)
    }

    /// Returns an ISO 639-1 code (matching `Transcript.detectedLanguageCode`
    /// and `DictationLanguage.isoCode`'s existing format) or `nil` if the
    /// text is empty or the recognizer isn't confident enough to trust.
    static func detect(_ text: String) -> String? {
        guard let hypothesis = hypothesis(text), hypothesis.confidence >= minimumConfidence else { return nil }
        return hypothesis.languageCode
    }
}
