@testable import EchoNode
import Testing

struct WhisperHallucinationFilterTests {
    @Test func collapsesTheExactRealReproductionCase() {
        // The real, live-verified repro from docs/RESEARCH.md's M31 entry:
        // a 3-minute low-level noise stretch decoded as "Thank you." x5.
        let text = "So I guess we have our domains. Thank you. Thank you. Thank you. Thank you. Thank you. Okay, that's fine."
        let result = WhisperHallucinationFilter.collapseRepetitionLoops(text)
        #expect(result == "So I guess we have our domains. Thank you. Okay, that's fine.")
    }

    @Test func leavesTextWithNoRepetitionUnchanged() {
        let text = "This is a normal sentence. Here is another one. And a third."
        #expect(WhisperHallucinationFilter.collapseRepetitionLoops(text) == text)
    }

    @Test func leavesTwoRepeatsUntouchedBelowTheCollapseThreshold() {
        let text = "Stop. Stop. Let's continue."
        #expect(WhisperHallucinationFilter.collapseRepetitionLoops(text) == text)
    }

    @Test func collapsesExactlyThreeIdenticalSentences() {
        let text = "Stop. Stop. Stop. Let's continue."
        #expect(WhisperHallucinationFilter.collapseRepetitionLoops(text) == "Stop. Let's continue.")
    }

    @Test func matchingIsWhitespaceInsensitive() {
        // Whisper's own decoder loop repeats the identical token sequence
        // each iteration, so case stays consistent in a real hallucination —
        // only whitespace between segments varies (WhisperKit joins
        // per-window results with a fixed separator).
        let text = "Thank you.  Thank you. Thank you.   Moving on."
        #expect(WhisperHallucinationFilter.collapseRepetitionLoops(text) == "Thank you.  Moving on.")
    }

    @Test func collapsesARunAtTheStartOfTheText() {
        let text = "Thank you. Thank you. Thank you. This is the real content."
        #expect(WhisperHallucinationFilter.collapseRepetitionLoops(text) == "Thank you. This is the real content.")
    }

    @Test func collapsesARunAtTheEndOfTheText() {
        let text = "This is the real content. Thank you. Thank you. Thank you."
        // The kept sentence is the first occurrence verbatim, trailing
        // space included — downstream `TextNormalizer.normalize` (already
        // run after this filter in `WhisperKitTranscriptionEngine`) is what
        // trims final whitespace, not this filter's job.
        #expect(WhisperHallucinationFilter.collapseRepetitionLoops(text) == "This is the real content. Thank you. ")
    }

    @Test func handlesTwoSeparateRepetitionLoopsInTheSameTranscript() {
        let text = "Okay. Okay. Okay. Real content here. Thank you. Thank you. Thank you."
        #expect(WhisperHallucinationFilter.collapseRepetitionLoops(text) == "Okay. Real content here. Thank you. ")
    }

    @Test func returnsEmptyTextUnchanged() {
        #expect(WhisperHallucinationFilter.collapseRepetitionLoops("") == "")
    }

    @Test func doesNotTouchARepeatedWordWithinASingleSentence() {
        let text = "We have our our domains, which is fine."
        #expect(WhisperHallucinationFilter.collapseRepetitionLoops(text) == text)
    }
}
