@testable import EchoNode
import FluidAudio
import SwiftUI
import Testing

/// M34, Settings → Experimental. Real audio rarely produces a genuinely
/// low-confidence word from clean synthetic (`say`) test audio, so this
/// exercises the pure matching/threshold logic directly against constructed
/// `TokenTiming`s rather than relying on a live low-confidence sample.
struct ConfidenceHighlighterTests {
    @Test func highConfidenceWordsAreNotHighlighted() {
        let timings = [
            TokenTiming(token: "hello", tokenId: 0, startTime: 0, endTime: 0.4, confidence: 0.95),
            TokenTiming(token: "world", tokenId: 1, startTime: 0.4, endTime: 0.8, confidence: 0.9)
        ]
        let result = ConfidenceHighlighter.highlighted("hello world", tokenTimings: timings)
        for run in result.runs {
            #expect(run.foregroundColor == nil)
            #expect(run.underlineStyle == nil)
        }
    }

    @Test func lowConfidenceWordIsHighlighted() throws {
        let timings = [
            TokenTiming(token: "hello", tokenId: 0, startTime: 0, endTime: 0.4, confidence: 0.95),
            TokenTiming(token: "world", tokenId: 1, startTime: 0.4, endTime: 0.8, confidence: 0.6)
        ]
        let result = ConfidenceHighlighter.highlighted("hello world", tokenTimings: timings)
        let worldRange = try #require(result.range(of: "world"))
        #expect(result[worldRange].foregroundColor == .orange)
        #expect(result[worldRange].underlineStyle == .single)

        let helloRange = try #require(result.range(of: "hello"))
        #expect(result[helloRange].foregroundColor == nil)
    }

    @Test func confidenceExactlyAtThresholdIsNotHighlighted() {
        let timings = [
            TokenTiming(
                token: "hello", tokenId: 0, startTime: 0, endTime: 0.4,
                confidence: ConfidenceHighlighter.lowConfidenceThreshold
            )
        ]
        let result = ConfidenceHighlighter.highlighted("hello", tokenTimings: timings)
        #expect(result.runs.first?.foregroundColor == nil)
    }

    @Test func sentencePieceMarkerIsStrippedBeforeMatching() throws {
        let timings = [
            TokenTiming(token: "▁world", tokenId: 0, startTime: 0, endTime: 0.4, confidence: 0.5)
        ]
        let result = ConfidenceHighlighter.highlighted("hello world", tokenTimings: timings)
        let worldRange = try #require(result.range(of: "world"))
        #expect(result[worldRange].foregroundColor == .orange)
    }

    @Test func tokenNotFoundInTextIsSkippedWithoutAffectingOthers() throws {
        let timings = [
            TokenTiming(token: "goodbye", tokenId: 0, startTime: 0, endTime: 0.4, confidence: 0.4),
            TokenTiming(token: "world", tokenId: 1, startTime: 0.4, endTime: 0.8, confidence: 0.4)
        ]
        let result = ConfidenceHighlighter.highlighted("hello world", tokenTimings: timings)
        let worldRange = try #require(result.range(of: "world"))
        #expect(result[worldRange].foregroundColor == .orange)
    }

    @Test func emptyTokenTimingsReturnsPlainText() {
        let result = ConfidenceHighlighter.highlighted("hello world", tokenTimings: [])
        #expect(String(result.characters) == "hello world")
        for run in result.runs {
            #expect(run.foregroundColor == nil)
        }
    }

    // MARK: - hasLowConfidenceWord (M49)

    @Test func hasLowConfidenceWordIsFalseForNilTimings() {
        #expect(!ConfidenceHighlighter.hasLowConfidenceWord(in: nil))
    }

    @Test func hasLowConfidenceWordIsFalseForEmptyTimings() {
        #expect(!ConfidenceHighlighter.hasLowConfidenceWord(in: []))
    }

    @Test func hasLowConfidenceWordIsFalseWhenEveryWordIsConfident() {
        let timings = [
            TokenTiming(token: "hello", tokenId: 0, startTime: 0, endTime: 0.4, confidence: 0.95),
            TokenTiming(token: "world", tokenId: 1, startTime: 0.4, endTime: 0.8, confidence: 0.9)
        ]
        #expect(!ConfidenceHighlighter.hasLowConfidenceWord(in: timings))
    }

    @Test func hasLowConfidenceWordIsTrueWhenOneWordIsBelowThreshold() {
        let timings = [
            TokenTiming(token: "hello", tokenId: 0, startTime: 0, endTime: 0.4, confidence: 0.95),
            TokenTiming(token: "world", tokenId: 1, startTime: 0.4, endTime: 0.8, confidence: 0.6)
        ]
        #expect(ConfidenceHighlighter.hasLowConfidenceWord(in: timings))
    }

    @Test func certainWordsDoNotTriggerReview() {
        let timings = [TokenTiming(token: "hello", tokenId: 0, startTime: 0, endTime: 0.4, confidence: 1.0)]
        #expect(!ConfidenceHighlighter.hasLowConfidenceWord(in: timings))
    }

    // MARK: - Fast path and scan order

    @Test func aConfidentTranscriptComesBackUnchangedWithoutBeingScanned() {
        let text = transcript(wordCount: 4000)
        let timings = (0 ..< 4000).map { token("word\($0)", confidence: 0.95) }

        let started = ContinuousClock.now
        let result = ConfidenceHighlighter.highlighted(text, tokenTimings: timings)
        let elapsed = ContinuousClock.now - started

        #expect(String(result.characters) == text)
        #expect(result.runs.allSatisfy { $0.foregroundColor == nil && $0.underlineStyle == nil })
        #expect(elapsed < .milliseconds(200))
    }

    @Test func tokensAreStillMatchedInOneForwardPass() {
        // "mat" is consumed first, so "cat" — earlier in the text — can no
        // longer be found, exactly as the sequential search always behaved.
        let timings = [
            token("mat", confidence: 0.4),
            token("cat", confidence: 0.4)
        ]

        let result = ConfidenceHighlighter.highlighted("the cat sat on the mat", tokenTimings: timings)

        #expect(highlightedWords(in: result) == ["mat"])
        #expect(flaggedOffsets(in: result) == Array(19 ..< 22))
    }

    @Test func aLongTranscriptWithMissingTokensIsStillMatchedQuickly() {
        let wordCount = 4000
        let text = transcript(wordCount: wordCount)
        var timings: [TokenTiming] = []
        var expected: [String] = []
        var expectedFlagged: Set<Int> = []
        var offset = 0
        for index in 0 ..< wordCount {
            let word = "word\(index)"
            // Every seventh timing was rewritten after it was computed, so it
            // can't be found; every sixty-first confident word is flagged.
            if index % 7 == 3 {
                timings.append(token("rewritten\(index)", confidence: 0.4))
            } else if index % 61 == 0 {
                timings.append(token(word, confidence: 0.4))
                expected.append(word)
                expectedFlagged.formUnion(offset ..< offset + word.count)
            } else {
                timings.append(token(word, confidence: 0.95))
            }
            offset += word.count + 1
        }

        let started = ContinuousClock.now
        let result = ConfidenceHighlighter.highlighted(text, tokenTimings: timings)
        let elapsed = ContinuousClock.now - started

        #expect(highlightedWords(in: result) == expected)
        #expect(Set(flaggedOffsets(in: result)) == expectedFlagged)
        // Generous: a full scan per missing token is the failure this guards
        // against, and that was orders of magnitude slower than this on the
        // same input.
        #expect(elapsed < .seconds(2))
    }

    /// Alternating `a`/`b`, so every single letter and both of the two-letter
    /// runs occur thousands of times: a one-character anchor has to verify
    /// ~5,000 candidates per token, and each of these tokens only fails at its
    /// last pair. Every one of them ends in `aa` or `bb`, which never occurs in
    /// the transcript, so the pair index rejects it without walking anything.
    @Test func aTranscriptOfTwoRepeatedCharactersDoesNotSlowDownMissingTokens() {
        let text = String((0 ..< 10000).map { $0.isMultiple(of: 2) ? "a" : "b" }.joined())
        let timings = (0 ..< 200).map { index in
            let run = String(repeating: "ab", count: 20 + index) + (index.isMultiple(of: 2) ? "aa" : "bb")
            return token(run, confidence: 0.4)
        }

        let started = ContinuousClock.now
        let result = ConfidenceHighlighter.highlighted(text, tokenTimings: timings)
        let elapsed = ContinuousClock.now - started

        #expect(String(result.characters) == text)
        #expect(result.runs.allSatisfy { $0.foregroundColor == nil })
        #expect(elapsed < .milliseconds(400))
    }

    // MARK: - Equivalence with the straightforward sequential walk

    /// The indexed match has to make exactly the choices the plain
    /// `String.range(of:range:)` walk made: same leftmost occurrence, same
    /// skip for a token that isn't there, same forward-only order.
    @Test func indexedMatchingAgreesWithTheStraightforwardWalk() {
        for fixture in Fixtures.all {
            let timings = fixture.tokens.enumerated().map { index, entry in
                TokenTiming(token: entry.token, tokenId: index, startTime: 0, endTime: 0, confidence: entry.confidence)
            }
            let result = ConfidenceHighlighter.highlighted(fixture.text, tokenTimings: timings)
            #expect(
                flaggedOffsets(in: result) == Self.straightforwardFlaggedOffsets(fixture.text, timings: timings),
                "\(fixture.name)"
            )
        }
    }

    // MARK: - Helpers

    private struct Fixture {
        struct Token {
            let token: String
            let confidence: Float
        }

        let name: String
        let text: String
        let tokens: [Token]
    }

    private enum Fixtures {
        static let all: [Fixture] = [
            Fixture(
                name: "plain sentences",
                text: "Hello there. How are you? Fine, thanks.",
                tokens: [
                    .init(token: "▁Hello", confidence: 0.3), .init(token: "there", confidence: 0.99),
                    .init(token: "How", confidence: 0.99), .init(token: "are", confidence: 0.4),
                    .init(token: "you", confidence: 0.99), .init(token: "thanks", confidence: 0.5)
                ]
            ),
            Fixture(
                name: "repeated words",
                text: "the cat sat on the mat, the end",
                tokens: [
                    .init(token: "the", confidence: 0.5), .init(token: "cat", confidence: 0.99),
                    .init(token: "the", confidence: 0.5), .init(token: "end", confidence: 0.5),
                    .init(token: "the", confidence: 0.5)
                ]
            ),
            Fixture(
                name: "a word missing from the text",
                text: "one two three four",
                tokens: [
                    .init(token: "one", confidence: 0.5), .init(token: "five", confidence: 0.2),
                    .init(token: "three", confidence: 0.5), .init(token: "two", confidence: 0.2)
                ]
            ),
            Fixture(
                name: "accents and non-latin scripts",
                text: "café crème, 世界和平, déjà vu",
                tokens: [
                    .init(token: "café", confidence: 0.3), .init(token: "世界和平", confidence: 0.3),
                    .init(token: "vu", confidence: 0.3), .init(token: "déjà", confidence: 0.9)
                ]
            ),
            Fixture(
                name: "emoji and whitespace",
                text: "ok 👋🏽 family 👨‍👩‍👧‍👦 done",
                tokens: [
                    .init(token: "▁ok", confidence: 0.3), .init(token: "👋🏽", confidence: 0.3),
                    .init(token: "  ", confidence: 0.1), .init(token: "👨‍👩‍👧‍👦", confidence: 0.3),
                    .init(token: "done", confidence: 0.3)
                ]
            ),
            Fixture(
                name: "punctuation-only tokens",
                text: "wait, what? yes!",
                tokens: [
                    .init(token: "wait", confidence: 0.2), .init(token: ",", confidence: 0.2),
                    .init(token: "▁▁", confidence: 0.1), .init(token: "?", confidence: 0.2),
                    .init(token: "yes", confidence: 0.2)
                ]
            )
        ]
    }

    private func transcript(wordCount: Int) -> String {
        (0 ..< wordCount).map { "word\($0)" }.joined(separator: " ")
    }

    private func token(_ text: String, confidence: Float) -> TokenTiming {
        TokenTiming(token: text, tokenId: 0, startTime: 0, endTime: 0, confidence: confidence)
    }

    /// The words (in text order) that ended up flagged.
    private func highlightedWords(in result: AttributedString) -> [String] {
        result.runs
            .filter { $0.foregroundColor == .orange && $0.underlineStyle == .single }
            .map { String(result[$0.range].characters) }
    }

    /// Every character offset that ended up flagged, in text order. Adjacent
    /// highlights merge into one run, so this compares what is marked rather
    /// than how it was split up.
    private func flaggedOffsets(in result: AttributedString) -> [Int] {
        var offsets: [Int] = []
        for run in result.runs where run.foregroundColor == .orange && run.underlineStyle == .single {
            let start = result[result.startIndex ..< run.range.lowerBound].characters.count
            offsets.append(contentsOf: start ..< start + result[run.range].characters.count)
        }
        return offsets
    }

    /// The same offsets, expanded from the reference walk's ranges.
    private static func straightforwardFlaggedOffsets(_ text: String, timings: [TokenTiming]) -> [Int] {
        var offsets: [Int] = []
        var searchStart = text.startIndex
        for timing in timings {
            let cleaned = timing.token
                .replacingOccurrences(of: "▁", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty,
                  let range = text.range(of: cleaned, range: searchStart ..< text.endIndex)
            else { continue }
            searchStart = range.upperBound
            guard timing.confidence < ConfidenceHighlighter.lowConfidenceThreshold else { continue }
            let start = text.distance(from: text.startIndex, to: range.lowerBound)
            let end = text.distance(from: text.startIndex, to: range.upperBound)
            offsets.append(contentsOf: start ..< end)
        }
        return offsets
    }
}
