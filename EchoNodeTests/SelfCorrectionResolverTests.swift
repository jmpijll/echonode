@testable import EchoNode
import Testing

struct SelfCorrectionResolverTests {
    @Test func keepsOnlyWhatFollowsTheCue() {
        let result = SelfCorrectionResolver.resolve("Set up a meeting for tomorrow no wait I mean Friday")
        #expect(result == "Friday")
    }

    @Test func usesTheLastCueWhenSeveralAppear() {
        let result = SelfCorrectionResolver.resolve("Call John no wait call Sarah, sorry I mean call Emma")
        #expect(result == "call Emma")
    }

    @Test func textWithNoCueIsUnchanged() {
        let text = "This is a perfectly normal sentence"
        #expect(SelfCorrectionResolver.resolve(text) == text)
    }

    @Test func cueWithNothingMeaningfulAfterItIsLeftUnchanged() {
        let text = "I already told you, no wait"
        #expect(SelfCorrectionResolver.resolve(text) == text)
    }

    @Test func doesNotTreatAmbiguousDiscourseWordsAsCorrections() {
        // "actually" mid-sentence is intentionally excluded from the cue list.
        let text = "I actually think this is right"
        #expect(SelfCorrectionResolver.resolve(text) == text)
    }
}
