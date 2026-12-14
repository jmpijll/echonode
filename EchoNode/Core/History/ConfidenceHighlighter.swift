import FluidAudio
import SwiftUI

/// Settings → Dictation — turns per-word confidence into a visible
/// highlight on the raw transcript in History, so real recognition problems
/// are easy to spot at a glance.
///
/// Deliberately a pure, best-effort text match rather than an exact
/// character-offset mapping: `TokenTiming.token` strings come from three
/// different tokenizers (FluidAudio's SentencePiece markers, WhisperKit's
/// leading-space word boundaries, Apple's plain words) with no shared
/// representation, so this sequentially searches for each token's cleaned
/// text in the remaining, not-yet-consumed portion of the string. A token
/// that can't be found (e.g. vocabulary boosting rewrote that word after
/// timings were computed — see `CapturedDictation.tokenTimings`'s doc
/// comment) is silently skipped, not an error: an incomplete highlight is
/// the correct, honest degradation for an experimental diagnostic feature,
/// not a reason to fail or mislabel the rest of the text.
nonisolated enum ConfidenceHighlighter {
    /// Below this, a word is flagged. Chosen from real test data:
    /// actually-wrong words scored 0.61-0.66, correct neighbors scored
    /// 0.87-0.97 — 0.7 sits cleanly in the gap observed there. Not yet
    /// validated across a larger sample.
    static let lowConfidenceThreshold: Float = 0.7

    /// Whether any token falls below `lowConfidenceThreshold` — the trigger
    /// condition the insertion-time marker and review-before-insert gate
    /// both share, including Nemotron Unified token probabilities.
    static func hasLowConfidenceWord(in tokenTimings: [TokenTiming]?) -> Bool {
        (tokenTimings ?? []).contains { $0.confidence < lowConfidenceThreshold }
    }

    /// The text, with every word the recognizer wasn't sure about marked.
    ///
    /// A transcript whose tokens are all confident can only ever come back
    /// unchanged, so it never reaches the search below: most History rows are
    /// that case, and rendering one should not cost a scan at all.
    static func highlighted(_ text: String, tokenTimings: [TokenTiming]) -> AttributedString {
        guard hasLowConfidenceWord(in: tokenTimings), !text.isEmpty else { return AttributedString(text) }
        return searching(text, for: tokenTimings)
    }

    /// Matches tokens against `text` in order, then builds the highlighted
    /// string from the ranges found — see `SearchIndex` for why the matching
    /// indexes the text instead of scanning the tail once per token.
    private static func searching(_ text: String, for tokenTimings: [TokenTiming]) -> AttributedString {
        let index = SearchIndex(text)
        var ranges: [Range<Int>] = []
        var searchStart = 0
        // A token the remaining text doesn't contain can never be found by a
        // later token either, since the search only moves forward: one search
        // per spelling, however often it repeats.
        var absent: Set<[Character]> = []
        for timing in tokenTimings {
            let token = cleaned(timing.token)
            guard !token.isEmpty, !absent.contains(token) else { continue }
            guard let found = index.firstMatch(of: token, from: searchStart) else {
                absent.insert(token)
                continue
            }
            searchStart = found.upperBound
            if timing.confidence < lowConfidenceThreshold {
                ranges.append(found)
            }
        }
        guard !ranges.isEmpty else { return AttributedString(text) }
        return index.attributed(highlighting: ranges)
    }

    /// One token's text without SentencePiece's word marker or stray spaces.
    private static func cleaned(_ token: String) -> [Character] {
        Array(token.replacingOccurrences(of: "▁", with: "").trimmingCharacters(in: .whitespacesAndNewlines))
    }
}

/// Character-offset view of one transcript: where each character sits, and
/// every offset at which each character occurs.
///
/// The straightforward implementation asks `String.range(of:range:)` once per
/// token, so a token missing from the remaining text searches all of it — and
/// a long transcript whose timings no longer match it (vocabulary boosting
/// rewrites words after the timings are computed) makes that O(tokens × text).
/// Anchoring each search on the token's rarest character and checking only
/// those candidate offsets keeps the same leftmost, forward-only match order
/// at a cost that follows the text once plus the few candidates per token.
private nonisolated struct SearchIndex {
    /// `starts[offset]` is character `offset`'s `String.Index`;
    /// `starts[count]` is `endIndex`.
    private let starts: [String.Index]
    /// Ascending character offsets where each character occurs.
    private let positions: [Character: [Int]]
    private let text: String

    init(_ text: String) {
        var starts: [String.Index] = []
        var positions: [Character: [Int]] = [:]
        starts.reserveCapacity(text.count + 1)
        positions.reserveCapacity(64)
        var offset = 0
        for index in text.indices {
            starts.append(index)
            positions[text[index], default: []].append(offset)
            offset += 1
        }
        starts.append(text.endIndex)
        self.starts = starts
        self.positions = positions
        self.text = text
    }

    /// The leftmost occurrence of `token` starting at or after `offset` —
    /// exactly what `String.range(of:range:)` from that offset would find.
    func firstMatch(of token: [Character], from offset: Int) -> Range<Int>? {
        guard let (anchorOffset, candidates) = anchor(of: token) else { return nil }
        var candidate = Self.lowerBound(offset + anchorOffset, in: candidates)
        while candidate < candidates.count {
            let start = candidates[candidate] - anchorOffset
            let end = start + token.count
            if end < starts.count, text[starts[start] ..< starts[end]].elementsEqual(token) {
                return start ..< end
            }
            candidate += 1
        }
        return nil
    }

    /// The text with `ranges` marked. Slices are appended rather than each
    /// range converted into an `AttributedString` index, which would walk the
    /// string from the start for every highlight.
    func attributed(highlighting ranges: [Range<Int>]) -> AttributedString {
        var result = AttributedString()
        var cursor = 0
        for range in ranges {
            result += AttributedString(text[starts[cursor] ..< starts[range.lowerBound]])
            var highlighted = AttributedString(text[starts[range.lowerBound] ..< starts[range.upperBound]])
            highlighted.foregroundColor = .orange
            highlighted.underlineStyle = .single
            result += highlighted
            cursor = range.upperBound
        }
        result += AttributedString(text[starts[cursor] ..< text.endIndex])
        return result
    }

    /// Which of the token's characters to anchor on (its own offset, plus the
    /// ascending offsets where it occurs). `nil` when any character of the
    /// token never occurs in the text, so no match is possible.
    private func anchor(of token: [Character]) -> (offset: Int, candidates: [Int])? {
        var best: (offset: Int, candidates: [Int])?
        for (offset, character) in token.enumerated() {
            guard let candidates = positions[character], !candidates.isEmpty else { return nil }
            if candidates.count < (best?.candidates.count ?? Int.max) {
                best = (offset, candidates)
            }
        }
        return best
    }

    /// The first index in the ascending `sorted` whose value is at least `value`.
    private static func lowerBound(_ value: Int, in sorted: [Int]) -> Int {
        var low = 0
        var high = sorted.count
        while low < high {
            let mid = low + (high - low) / 2
            if sorted[mid] < value {
                low = mid + 1
            } else {
                high = mid
            }
        }
        return low
    }
}
