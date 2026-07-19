import Foundation

/// Whisper-family models (large-v3-turbo here) can collapse into a
/// repetition loop on a long, low-energy, or ambiguous stretch of audio,
/// fabricating a stock training-data phrase (classically "Thank you.",
/// sourced from YouTube auto-caption outros) and repeating it verbatim
/// instead of recognizing silence — a well-documented Whisper failure mode,
/// confirmed live and 100% reproducible in this app's own file-transcription
/// path (see `docs/RESEARCH.md`'s M31 entry). WhisperKit's own decode-time
/// safety nets (`compressionRatioThreshold`, `logProbThreshold`,
/// `noSpeechThreshold` — all active by default) did not prevent it, matching
/// VoiceInk's own real-world experience needing a defensive post-process on
/// top of decoder tuning, not instead of it. Parakeet and Nemotron use a TDT
/// (transducer) architecture with no autoregressive decoder loop, so this
/// failure mode doesn't apply to them — this filter is wired into
/// `WhisperKitTranscriptionEngine` only, not the shared enhancement
/// pipeline every engine's output passes through.
nonisolated enum WhisperHallucinationFilter {
    /// A run of identical sentences shorter than this is treated as
    /// intentional speech (repeated for emphasis, e.g. "Stop. Stop. Stop.")
    /// and left untouched — matches the threshold VoiceInk's own shipped
    /// fix for this exact failure class uses.
    private static let minimumRunLengthToCollapse = 3

    /// Collapses a run of `minimumRunLengthToCollapse` or more consecutive,
    /// identical (case/whitespace-insensitive) sentences down to a single
    /// occurrence. One copy is kept, not removed entirely, since a loop can
    /// start from something the speaker genuinely said once.
    static func collapseRepetitionLoops(_ text: String) -> String {
        let sentences = sentences(in: text)
        guard sentences.count >= minimumRunLengthToCollapse else { return text }

        var result: [String] = []
        var index = 0
        while index < sentences.count {
            let current = sentences[index]
            var runEnd = index + 1
            while runEnd < sentences.count, normalized(sentences[runEnd]) == normalized(current) {
                runEnd += 1
            }
            if runEnd - index >= minimumRunLengthToCollapse {
                result.append(current)
            } else {
                result.append(contentsOf: sentences[index ..< runEnd])
            }
            index = runEnd
        }
        return result.joined()
    }

    private static func normalized(_ sentence: String) -> String {
        sentence.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// Foundation's own locale-aware sentence boundary detection — each
    /// substring includes its trailing whitespace, so `joined()` round-trips
    /// to the original text exactly when nothing was collapsed.
    private static func sentences(in text: String) -> [String] {
        guard !text.isEmpty else { return [] }
        var result: [String] = []
        text.enumerateSubstrings(in: text.startIndex..., options: [.bySentences]) { substring, _, _, _ in
            if let substring {
                result.append(substring)
            }
        }
        return result
    }
}
