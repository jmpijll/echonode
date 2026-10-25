import CoreMedia

// Copy of EchoNode/Core/Transcription/PhraseAssembler.swift (this package can't import
// the app target); keep the two in step. Carries `WordConfidence` instead of `TokenTiming`.

/// Assembles the result stream of one `DictationTranscriber` session into a
/// single transcript.
///
/// Observed behavior (the SDK interface carries no prose; verified against real
/// audio with the harness's `apple-phrases` probe):
/// - A *volatile* result (`isFinal == false`) holds the whole current phrase so
///   far, from the previous finalization point to the newest audio, and each
///   one supersedes the last.
/// - A *final* result closes a phrase. Its text carries its own leading space,
///   and punctuation can arrive as a separate, zero-length final or lead the
///   next phrase's text, so finals concatenate with no separator of their own.
/// - Results arrive in audio order.
///
/// - A boundary's punctuation can be reported twice: as its own zero-length
///   final and again at the start of the next phrase. The restated copy wins.
///
/// Only finals accumulate. The volatile tail is kept so text that was never
/// finalized (the session ended mid-phrase) is not lost.
nonisolated struct PhraseAssembler {
    private struct Phrase {
        let range: CMTimeRange
        let text: String
        let timings: [WordConfidence]?
    }

    private var finalized: [Phrase] = []
    private var volatile: [Phrase] = []
    private var finalizedEnd = CMTime.zero

    /// `timings` are the result's own run timings, or `nil` when word
    /// confidence wasn't requested.
    mutating func apply(range: CMTimeRange, isFinal: Bool, text: String, timings: [WordConfidence]?) {
        let phrase = Phrase(range: range, text: text, timings: timings)
        if isFinal {
            volatile.removeAll { $0.range.start < range.end }
            finalized.append(phrase)
            finalizedEnd = max(finalizedEnd, range.end)
        } else {
            // A volatile that starts before the finalized edge describes audio a
            // final already covers.
            guard range.start >= finalizedEnd else { return }
            volatile.removeAll { $0.range.start >= range.start || $0.range.end > range.start }
            volatile.append(phrase)
        }
    }

    /// Finalized then volatile phrases, minus zero-length phrases the next one restates.
    private var phrases: [Phrase] {
        let all = finalized + volatile
        return all.enumerated().compactMap { index, phrase in
            let restated = phrase.range.duration == .zero && index + 1 < all.count && all[index + 1].text.hasPrefix(phrase.text)
            return restated ? nil : phrase
        }
    }

    var text: String {
        phrases.map(\.text).joined().trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// `nil` when no result carried timings.
    var tokenTimings: [WordConfidence]? {
        let phrases = phrases
        guard phrases.contains(where: { $0.timings != nil }) else { return nil }
        return phrases.flatMap { $0.timings ?? [] }
    }
}
