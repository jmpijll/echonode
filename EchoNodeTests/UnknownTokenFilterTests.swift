@testable import EchoNode
import FluidAudio
import Foundation
import Testing

/// Cases taken from the 72 real `<unk>` occurrences in the Parakeet Ultra
/// audition, plus the edges (adjacent markers, start, end) and the text the
/// filter must not touch.
struct UnknownTokenFilterTests {
    @Test func aStandaloneMarkerBetweenWordsBecomesOneSpace() {
        #expect(UnknownTokenFilter.strip("not going to be goodbye <unk> this is") == "not going to be goodbye this is")
    }

    @Test func aMarkerOpeningAndClosingAQuoteAttachesToItsWord() {
        #expect(UnknownTokenFilter.strip("Key <unk>Wells<unk> basically lied") == "Key Wells basically lied")
    }

    @Test func aMarkerBeforeClosingPunctuationLeavesNoStraySpace() {
        #expect(UnknownTokenFilter.strip("één Brits pond <unk>GPP<unk>.") == "één Brits pond GPP.")
        #expect(UnknownTokenFilter.strip("pay amolai<unk>, bread") == "pay amolai, bread")
    }

    @Test func aMarkerBetweenTwoLettersOrDigitsKeepsThemApart() {
        #expect(UnknownTokenFilter.strip("hello<unk>world") == "hello world")
        #expect(UnknownTokenFilter.strip("AD 1000<unk>1300") == "AD 1000 1300")
    }

    @Test func adjacentMarkersAreOneGap() {
        #expect(UnknownTokenFilter.strip("a<unk><unk>b") == "a b")
        #expect(UnknownTokenFilter.strip("a <unk><unk> b") == "a b")
        #expect(UnknownTokenFilter.strip("a.<unk><unk>") == "a.")
    }

    @Test func aMarkerAtTheStartOrEndIsRemovedAndTheTextTrimmed() {
        #expect(UnknownTokenFilter.strip("<unk> Thank you.") == "Thank you.")
        #expect(UnknownTokenFilter.strip("<unk>Thank you") == "Thank you")
        #expect(UnknownTokenFilter.strip("La famille de la victime. <unk>") == "La famille de la victime.")
        #expect(UnknownTokenFilter.strip("une méthode de paiement.<unk>") == "une méthode de paiement.")
        #expect(UnknownTokenFilter.strip("<unk>") == "")
    }

    @Test func textWithoutTheMarkerIsReturnedExactlyAsIs() {
        let text = "  Use <div> here,  and <b>bold</b> too.\n"
        #expect(UnknownTokenFilter.strip(text) == text)
    }

    @Test func otherAngleBracketTextSurvivesNextToAMarker() {
        #expect(UnknownTokenFilter.strip("Use <div> here <unk> now") == "Use <div> here now")
        #expect(UnknownTokenFilter.strip("<UNK> and <unknown> stay") == "<UNK> and <unknown> stay")
    }

    @Test func onlyTheMarkerItselfCountsAsAMarkerToken() {
        #expect(UnknownTokenFilter.isMarker("<unk>"))
        #expect(UnknownTokenFilter.isMarker("▁<unk>"))
        #expect(!UnknownTokenFilter.isMarker("▁unk"))
        #expect(!UnknownTokenFilter.isMarker("<div>"))
    }

    @Test func tokenTimingsAndConfidencesStayAlignedWithTheRemainingWords() {
        func timing(_ token: String, _ start: TimeInterval, _ confidence: Float) -> TokenTiming {
            TokenTiming(token: token, tokenId: 1, startTime: start, endTime: start + 0.1, confidence: confidence)
        }
        let timings = [
            timing("▁Key", 0.0, 0.9), timing("▁<unk>", 0.1, 0.2), timing("▁Wells", 0.2, 0.8),
            timing("<unk>", 0.3, 0.1), timing("▁basically", 0.4, 0.7)
        ]

        let transcript = ParakeetTranscriptionEngine.strippingUnknownToken(
            text: "Key <unk>Wells<unk> basically", tokenTimings: timings
        )

        #expect(transcript.text == "Key Wells basically")
        #expect(transcript.tokenTimings?.map(\.token) == ["▁Key", "▁Wells", "▁basically"])
        #expect(transcript.tokenTimings?.map(\.confidence) == [0.9, 0.8, 0.7])
        #expect(transcript.tokenTimings?.map(\.startTime) == [0.0, 0.2, 0.4])
    }
}
