@testable import EchoNode
import FluidAudio
import Foundation
import SwiftData
import SwiftUI
import Testing

/// `HistoryRow` asks this cache for the same row on every layout pass, so the
/// point of these tests is what it *doesn't* do twice: decode, and highlight.
@MainActor
struct ConfidenceHighlightCacheTests {
    /// Stands in for the JSON decoder, so a test can count decodes.
    private final class Decoder {
        private(set) var calls: [Data] = []
        private let timings: [TokenTiming]?

        init(_ timings: [TokenTiming]?) {
            self.timings = timings
        }

        func decode(_ data: Data) -> [TokenTiming]? {
            calls.append(data)
            return timings
        }
    }

    private func token(_ text: String, confidence: Float) -> TokenTiming {
        TokenTiming(token: text, tokenId: 0, startTime: 0, endTime: 0, confidence: confidence)
    }

    private func highlightedWords(in result: AttributedString) -> [String] {
        result.runs
            .filter { $0.foregroundColor == .orange && $0.underlineStyle == .single }
            .map { String(result[$0.range].characters) }
    }

    @Test func theSecondLookAtTheSameRowComesFromTheCache() {
        let decoder = Decoder([token("world", confidence: 0.4)])
        let cache = ConfidenceHighlightCache(limit: 4, decode: decoder.decode)
        let data = Data([1])

        let first = cache.highlighted("hello world", confidenceData: data)
        let second = cache.highlighted("hello world", confidenceData: data)

        #expect(decoder.calls.count == 1)
        #expect(cache.count == 1)
        #expect(first == second)
        #expect(highlightedWords(in: first ?? AttributedString()) == ["world"])
    }

    @Test func otherTextOrOtherTimingsAreHighlightedAfresh() {
        let decoder = Decoder([token("world", confidence: 0.4)])
        let cache = ConfidenceHighlightCache(limit: 8, decode: decoder.decode)

        _ = cache.highlighted("hello world", confidenceData: Data([1]))
        _ = cache.highlighted("hello there", confidenceData: Data([1]))
        _ = cache.highlighted("hello world", confidenceData: Data([2]))

        #expect(decoder.calls.count == 3)
        #expect(cache.count == 3)
    }

    @Test func timingsThatCannotBeDecodedHighlightNothingForTheCostOfOneDecode() {
        let decoder = Decoder(nil)
        let cache = ConfidenceHighlightCache(limit: 4, decode: decoder.decode)

        #expect(cache.highlighted("hello world", confidenceData: Data([9])) == nil)
        #expect(cache.highlighted("hello world", confidenceData: Data([9])) == nil)
        #expect(decoder.calls.count == 1)
        #expect(cache.count == 1)
    }

    @Test func theCacheStaysBoundedAndDropsTheLeastRecentlyUsedRow() {
        let decoder = Decoder([token("world", confidence: 0.4)])
        let cache = ConfidenceHighlightCache(limit: 2, decode: decoder.decode)

        _ = cache.highlighted("a world", confidenceData: Data([1]))
        _ = cache.highlighted("b world", confidenceData: Data([2]))
        _ = cache.highlighted("a world", confidenceData: Data([1]))
        _ = cache.highlighted("c world", confidenceData: Data([3]))
        #expect(cache.count == 2)
        #expect(decoder.calls.count == 3)

        _ = cache.highlighted("a world", confidenceData: Data([1]))
        #expect(decoder.calls.count == 3)

        _ = cache.highlighted("b world", confidenceData: Data([2]))
        #expect(decoder.calls.count == 4)
    }

    @Test func realEncodedTimingsAreDecodedAndHighlighted() throws {
        let cache = ConfidenceHighlightCache()
        let data = try JSONEncoder().encode([
            token("hello", confidence: 0.95),
            token("world", confidence: 0.4)
        ])

        let first = try #require(cache.highlighted("hello world", confidenceData: data))
        let second = try #require(cache.highlighted("hello world", confidenceData: data))

        #expect(highlightedWords(in: first) == ["world"])
        #expect(first == second)
        #expect(cache.count == 1)
        cache.removeAll()
        #expect(cache.isEmpty)
    }

    // MARK: - Keys, budget and privacy

    /// `String` equality is canonical, so a text can be equal and still be
    /// made of different scalars. The key must not treat those as one row: the
    /// cached highlight carries the characters of whichever one built it.
    @Test func canonicallyEqualTextWithDifferentBytesIsNotShared() {
        let decoder = Decoder([token("café", confidence: 0.4)])
        let cache = ConfidenceHighlightCache(limit: 4, decode: decoder.decode)
        let composed = "caf\u{00E9} rose"
        let decomposed = "cafe\u{0301} rose"
        #expect(composed == decomposed)

        _ = cache.highlighted(composed, confidenceData: Data([1]))
        _ = cache.highlighted(decomposed, confidenceData: Data([1]))

        #expect(decoder.calls.count == 2)
        #expect(cache.count == 2)
    }

    @Test func theByteBudgetBoundsWhatIsKept() {
        let decoder = Decoder([token("world", confidence: 0.4)])
        // Each 100-character text costs the estimated 300 bytes.
        let cache = ConfidenceHighlightCache(limit: 10, byteBudget: 700, decode: decoder.decode)
        let texts = ["a", "b", "c"].map { String(repeating: $0, count: 100) }

        _ = cache.highlighted(texts[0], confidenceData: Data([1]))
        _ = cache.highlighted(texts[1], confidenceData: Data([2]))
        #expect(cache.count == 2)
        #expect(cache.byteCount == 600)

        _ = cache.highlighted(texts[2], confidenceData: Data([3]))
        #expect(cache.count == 2)
        #expect(cache.byteCount <= 700)
    }

    @Test func aTranscriptTooLargeToBeWorthASlotIsNotCached() {
        let decoder = Decoder([token("world", confidence: 0.4)])
        let cache = ConfidenceHighlightCache(limit: 4, maximumEntryBytes: 100, decode: decoder.decode)
        let text = String(repeating: "a", count: 100)

        #expect(cache.highlighted(text, confidenceData: Data([1])) != nil)
        #expect(cache.highlighted(text, confidenceData: Data([1])) != nil)

        #expect(decoder.calls.count == 2)
        #expect(cache.isEmpty)
    }

    @Test func deletingOrReplacingAHistoryEntryEmptiesTheCache() async throws {
        let container = try ModelContainer(
            for: DictationHistoryEntry.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let store = HistoryStore(context: container.mainContext)
        let data = try JSONEncoder().encode([token("world", confidence: 0.4)])
        let cache = ConfidenceHighlightCache.shared
        cache.removeAll()
        defer { cache.removeAll() }

        let entry = store.record(text: "hello world", rawText: "hello world", targetAppBundleID: nil, duration: 1, engine: "parakeet")
        _ = cache.highlighted("hello world", confidenceData: data)
        #expect(!cache.isEmpty)
        store.replaceText(of: entry, text: "hello there", rawText: "hello there", engine: "whisper")
        #expect(cache.isEmpty)

        _ = cache.highlighted("hello there", confidenceData: data)
        #expect(!cache.isEmpty)
        store.delete(entry)
        #expect(cache.isEmpty)

        _ = store.record(text: "another", rawText: "another", targetAppBundleID: nil, duration: 1, engine: "parakeet")
        _ = cache.highlighted("another", confidenceData: data)
        #expect(!cache.isEmpty)
        await store.deleteAll()
        #expect(cache.isEmpty)
    }
}
