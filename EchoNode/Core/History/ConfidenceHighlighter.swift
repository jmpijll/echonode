import FluidAudio
import SwiftUI

/// Settings → General → Advanced — turns per-word confidence into a visible
/// highlight on the raw transcript in History, so real recognition problems
/// are easy to spot at a glance (directly useful for the owner's planned
/// 100-sample validation pass, M43).
///
/// Deliberately a pure, best-effort text match rather than an exact
/// character-offset mapping: `TokenTiming.token` strings come from three
/// different tokenizers (FluidAudio's SentencePiece markers, WhisperKit's
/// leading-space word boundaries, Apple's plain words) with no shared
/// representation, so this sequentially searches for each token's cleaned
/// text in the remaining, not-yet-consumed portion of the string. A token
/// that can't be found (e.g. M22 vocabulary boosting rewrote that word after
/// timings were computed — see `CapturedDictation.tokenTimings`'s doc
/// comment) is silently skipped, not an error: an incomplete highlight is
/// the correct, honest degradation for an experimental diagnostic feature,
/// not a reason to fail or mislabel the rest of the text.
nonisolated enum ConfidenceHighlighter {
    /// Below this, a word is flagged. Chosen from this session's own real
    /// test data (`docs/RESEARCH.md`'s M33 third entry): actually-wrong
    /// words scored 0.61-0.66, correct neighbors scored 0.87-0.97 — 0.7
    /// sits cleanly in the gap observed there. Not yet validated across a
    /// larger sample; a candidate for real tuning once M43 runs.
    static let lowConfidenceThreshold: Float = 0.7

    /// Whether any token falls below `lowConfidenceThreshold` — the trigger
    /// condition M49's insertion-time marker and review-before-insert gate
    /// both share. Nemotron's confidence is hardcoded to 1.0 upstream, so
    /// this naturally never fires for it — no separate engine check needed.
    static func hasLowConfidenceWord(in tokenTimings: [TokenTiming]?) -> Bool {
        (tokenTimings ?? []).contains { $0.confidence < lowConfidenceThreshold }
    }

    static func highlighted(_ text: String, tokenTimings: [TokenTiming]) -> AttributedString {
        var result = AttributedString(text)
        var searchStart = text.startIndex
        for timing in tokenTimings {
            let cleaned = timing.token
                .replacingOccurrences(of: "▁", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty,
                  let sourceRange = text.range(of: cleaned, range: searchStart ..< text.endIndex)
            else { continue }
            searchStart = sourceRange.upperBound
            guard timing.confidence < lowConfidenceThreshold,
                  let attributedRange = Range(sourceRange, in: result)
            else { continue }
            result[attributedRange].foregroundColor = .orange
            result[attributedRange].underlineStyle = .single
        }
        return result
    }
}
