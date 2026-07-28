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

    @Test func hasLowConfidenceWordMatchesNemotronsHardcoded1_0Confidence() {
        // Nemotron's confidence is hardcoded to 1.0 upstream — this is the
        // exact mechanism by which M49's marker/review gate never trigger
        // for it, with no separate engine check needed anywhere.
        let timings = [TokenTiming(token: "hello", tokenId: 0, startTime: 0, endTime: 0.4, confidence: 1.0)]
        #expect(!ConfidenceHighlighter.hasLowConfidenceWord(in: timings))
    }
}
