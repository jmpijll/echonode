import FluidAudio
import Foundation
import SwiftUI

/// Keeps the expensive parts of a History row's confidence highlight: the JSON
/// decode of its token timings, and the highlighted `AttributedString` itself.
///
/// `HistoryRow.body` is evaluated again for every layout pass, and `List`
/// recycles rows, so both steps would otherwise be repeated over the same
/// transcript: decoding thousands of timings, then matching each of them
/// against the text. Equal text and equal `confidenceData` can only produce
/// the same highlight, which is what makes them the cache key.
///
/// Bounded, least-recently-used: a long History scrolls through more
/// transcripts than are worth holding, and highlighting one again is a scroll
/// tick's work.
@MainActor
final class ConfidenceHighlightCache {
    /// A decoded `nil` is a result too — undecodable timings never highlight
    /// anything, and re-decoding them on every pass would be wasted work.
    private struct Entry {
        let highlight: AttributedString?
    }

    private struct Key: Hashable {
        let text: String
        let confidenceData: Data
    }

    /// One screenful of rows, with room for the ones just scrolled past and for
    /// a row showing both its text and its raw text.
    static let defaultLimit = 64

    /// The cache the History list renders through.
    static let shared = ConfidenceHighlightCache()

    private let limit: Int
    private let decode: @MainActor (Data) -> [TokenTiming]?
    private var entries: [Key: Entry] = [:]
    /// Keys in use order, least recent first; never longer than `limit`.
    private var recency: [Key] = []

    init(
        limit: Int = ConfidenceHighlightCache.defaultLimit,
        decode: @escaping @MainActor (Data) -> [TokenTiming]? = ConfidenceHighlightCache.decodeTimings
    ) {
        self.limit = max(1, limit)
        self.decode = decode
    }

    /// `nil` when the entry has no confidence data or it can't be decoded — the
    /// same "just show the text" outcome, without repeating the work.
    func highlighted(_ text: String, confidenceData: Data) -> AttributedString? {
        let key = Key(text: text, confidenceData: confidenceData)
        if let entry = entries[key] {
            moveToMostRecent(key)
            return entry.highlight
        }
        let highlight = decode(confidenceData).map { ConfidenceHighlighter.highlighted(text, tokenTimings: $0) }
        entries[key] = Entry(highlight: highlight)
        recency.append(key)
        evictOverflow()
        return highlight
    }

    /// How many rows are held — what the bounded-cache tests read.
    var count: Int {
        entries.count
    }

    var isEmpty: Bool {
        entries.isEmpty
    }

    func removeAll() {
        entries.removeAll()
        recency.removeAll()
    }

    private func moveToMostRecent(_ key: Key) {
        guard let index = recency.firstIndex(of: key) else { return }
        recency.remove(at: index)
        recency.append(key)
    }

    private func evictOverflow() {
        while recency.count > limit, let oldest = recency.first {
            recency.removeFirst()
            entries[oldest] = nil
        }
    }

    private static func decodeTimings(_ data: Data) -> [TokenTiming]? {
        try? JSONDecoder().decode([TokenTiming].self, from: data)
    }
}
