import CryptoKit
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
/// Both parts of that key are stored as SHA-256 digests rather than the values:
/// a History row's timings are a few hundred kilobytes, and passing a dictation
/// through here must not leave the text lying around in memory after the store
/// deletes or replaces it (`HistoryStore` empties this cache when it does).
/// Hashing the UTF-8 *bytes* also keeps canonically equal strings apart: "é" as
/// one scalar and as "e" plus a combining accent compare equal as `String`s, but
/// they must not share a highlight rendered from the other's characters.
///
/// Bounded twice over — a fixed number of rows, and an estimated byte budget —
/// because a History can hold transcript after transcript. Rows too large to be
/// worth one of those slots are highlighted each time instead of cached.
@MainActor
final class ConfidenceHighlightCache {
    private struct Key: Hashable {
        let text: SHA256.Digest
        let confidenceData: SHA256.Digest
        /// Making the key's own lengths part of it keeps a slot's declared cost
        /// tied to the bytes that produced the digest.
        let textBytes: Int
        let dataBytes: Int

        init(text: String, confidenceData: Data) {
            let utf8 = Data(text.utf8)
            self.text = SHA256.hash(data: utf8)
            self.confidenceData = SHA256.hash(data: confidenceData)
            textBytes = utf8.count
            dataBytes = confidenceData.count
        }
    }

    /// A decoded `nil` is a result too — undecodable timings never highlight
    /// anything, and re-decoding them on every pass would be wasted work.
    private struct Entry {
        let highlight: AttributedString?
        let bytes: Int
    }

    /// One screenful of rows, with room for the ones just scrolled past and for
    /// a row showing both its text and its raw text.
    static let defaultLimit = 32
    /// ~2 MB of estimated highlight storage.
    static let defaultByteBudget = 2 * 1024 * 1024
    /// A single transcript above this is not cached: it would evict every other
    /// row for one entry.
    static let defaultMaximumEntryBytes = 512 * 1024
    /// An `AttributedString` keeps its own copy of the characters plus their
    /// attribute runs, so this deliberately overestimates what one row costs;
    /// the point is to bound memory, not to measure it.
    private static let estimatedBytesPerCharacter = 3

    /// The cache the History list renders through.
    static let shared = ConfidenceHighlightCache()

    private let limit: Int
    private let byteBudget: Int
    private let maximumEntryBytes: Int
    private let decode: @MainActor (Data) -> [TokenTiming]?
    private var entries: [Key: Entry] = [:]
    /// Keys in use order, least recent first; never longer than `limit`.
    private var recency: [Key] = []
    private var cachedBytes = 0

    init(
        limit: Int = ConfidenceHighlightCache.defaultLimit,
        byteBudget: Int = ConfidenceHighlightCache.defaultByteBudget,
        maximumEntryBytes: Int = ConfidenceHighlightCache.defaultMaximumEntryBytes,
        decode: @escaping @MainActor (Data) -> [TokenTiming]? = ConfidenceHighlightCache.decodeTimings
    ) {
        self.limit = max(1, limit)
        self.byteBudget = max(0, byteBudget)
        self.maximumEntryBytes = maximumEntryBytes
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
        let bytes = key.textBytes * Self.estimatedBytesPerCharacter
        guard bytes <= maximumEntryBytes else { return highlight }
        entries[key] = Entry(highlight: highlight, bytes: bytes)
        recency.append(key)
        cachedBytes += bytes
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

    /// The estimated storage in use, for the byte-budget test.
    var byteCount: Int {
        cachedBytes
    }

    func removeAll() {
        entries.removeAll()
        recency.removeAll()
        cachedBytes = 0
    }

    private func moveToMostRecent(_ key: Key) {
        guard let index = recency.firstIndex(of: key) else { return }
        recency.remove(at: index)
        recency.append(key)
    }

    private func evictOverflow() {
        while let oldest = recency.first, recency.count > limit || cachedBytes > byteBudget {
            recency.removeFirst()
            if let entry = entries.removeValue(forKey: oldest) {
                cachedBytes -= entry.bytes
            }
        }
    }

    private static func decodeTimings(_ data: Data) -> [TokenTiming]? {
        try? JSONDecoder().decode([TokenTiming].self, from: data)
    }
}
