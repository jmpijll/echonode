import CoreMedia
@testable import EchoNode
import FluidAudio
import Testing

struct PhraseAssemblerTests {
    private func range(_ start: Double, _ end: Double) -> CMTimeRange {
        CMTimeRange(
            start: CMTime(seconds: start, preferredTimescale: 600),
            end: CMTime(seconds: end, preferredTimescale: 600)
        )
    }

    private func timing(_ token: String, _ start: Double, _ end: Double) -> TokenTiming {
        TokenTiming(token: token, tokenId: 0, startTime: start, endTime: end, confidence: 0.9)
    }

    @Test func twoFinalizedPhrasesBothSurvive() {
        var assembler = PhraseAssembler()
        assembler.apply(range: range(0, 5), isFinal: true, text: "The first sentence", timings: nil)
        assembler.apply(range: range(5, 11), isFinal: true, text: " after a pause", timings: nil)

        #expect(assembler.text == "The first sentence after a pause")
    }

    @Test func volatileRevisionsReplaceEachOtherAndTheFinalReplacesTheVolatile() {
        var assembler = PhraseAssembler()
        assembler.apply(range: range(0, 1), isFinal: false, text: "The", timings: nil)
        assembler.apply(range: range(0, 2), isFinal: false, text: "The first sent", timings: nil)
        assembler.apply(range: range(0, 3), isFinal: false, text: "The first sentence", timings: nil)
        #expect(assembler.text == "The first sentence")

        assembler.apply(range: range(0, 5), isFinal: true, text: "The first sentence", timings: nil)
        assembler.apply(range: range(5, 6), isFinal: false, text: " and", timings: nil)
        assembler.apply(range: range(5, 7), isFinal: false, text: " and then", timings: nil)

        #expect(assembler.text == "The first sentence and then")
    }

    @Test func punctuationFinalsJoinWithoutSeparators() {
        var assembler = PhraseAssembler()
        assembler.apply(range: range(0, 5), isFinal: true, text: "Hello there", timings: nil)
        assembler.apply(range: range(5, 5), isFinal: true, text: ".", timings: nil)
        assembler.apply(range: range(5, 9), isFinal: true, text: " How are you", timings: nil)
        assembler.apply(range: range(9, 9), isFinal: true, text: "?", timings: nil)

        #expect(assembler.text == "Hello there. How are you?")
    }

    @Test func punctuationRestatedByTheNextPhraseIsNotDoubled() {
        var assembler = PhraseAssembler()
        assembler.apply(range: range(0, 5), isFinal: true, text: "Done here", timings: nil)
        assembler.apply(range: range(5, 5), isFinal: true, text: ".", timings: nil)
        assembler.apply(range: range(5, 7), isFinal: false, text: ". Next one", timings: nil)
        #expect(assembler.text == "Done here. Next one")

        assembler.apply(range: range(5, 9), isFinal: true, text: ". Next one", timings: nil)
        #expect(assembler.text == "Done here. Next one")
    }

    @Test func aFinalWhoseRangeStartsLaterThanItsVolatilesStillReplacesThem() {
        // Observed: the final of a phrase can start after the first volatile did.
        var assembler = PhraseAssembler()
        assembler.apply(range: range(5.28, 9.12), isFinal: false, text: " after a long pause", timings: nil)
        assembler.apply(range: range(5.94, 11.04), isFinal: true, text: " after a long pause", timings: nil)

        #expect(assembler.text == "after a long pause")
    }

    @Test func staleVolatileBehindTheFinalizedEdgeIsIgnored() {
        var assembler = PhraseAssembler()
        assembler.apply(range: range(0, 5), isFinal: true, text: "Done", timings: nil)
        assembler.apply(range: range(0, 4), isFinal: false, text: "Don", timings: nil)

        #expect(assembler.text == "Done")
    }

    @Test func unfinalizedTailIsKeptWhenTheSessionEnds() {
        var assembler = PhraseAssembler()
        assembler.apply(range: range(0, 5), isFinal: true, text: "First", timings: nil)
        assembler.apply(range: range(5, 7), isFinal: false, text: " second", timings: nil)

        #expect(assembler.text == "First second")
    }

    @Test func timingsAccumulateAcrossPhrasesAndMatchTheText() {
        var assembler = PhraseAssembler()
        assembler.apply(range: range(0, 5), isFinal: true, text: "One two", timings: [timing("One", 0, 1), timing(" two", 1, 2)])
        assembler.apply(range: range(5, 9), isFinal: false, text: " three", timings: [timing(" three", 5, 6)])
        assembler.apply(
            range: range(5, 9), isFinal: false, text: " three four",
            timings: [timing(" three", 5, 6), timing(" four", 6, 7)]
        )

        let tokens = assembler.tokenTimings?.map(\.token)
        #expect(tokens == ["One", " two", " three", " four"])
        #expect(tokens?.joined() == "One two three four")
    }

    @Test func timingsAreNilWhenNoResultCarriedAny() {
        var assembler = PhraseAssembler()
        assembler.apply(range: range(0, 5), isFinal: true, text: "No timings", timings: nil)

        #expect(assembler.tokenTimings == nil)
    }

    @Test func emptyAssemblerHasNoText() {
        #expect(PhraseAssembler().text.isEmpty)
        #expect(PhraseAssembler().tokenTimings == nil)
    }
}
