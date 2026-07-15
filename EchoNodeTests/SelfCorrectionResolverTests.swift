@testable import EchoNode
import Testing

struct SelfCorrectionResolverTests {
    @Test func keepsOnlyWhatFollowsTheCue() {
        let result = SelfCorrectionResolver.resolve("Set up a meeting for tomorrow no wait I mean Friday", language: .english)
        #expect(result == "Friday")
    }

    @Test func usesTheLastCueWhenSeveralAppear() {
        let result = SelfCorrectionResolver.resolve("Call John no wait call Sarah, sorry I mean call Emma", language: .english)
        #expect(result == "call Emma")
    }

    @Test func textWithNoCueIsUnchanged() {
        let text = "This is a perfectly normal sentence"
        #expect(SelfCorrectionResolver.resolve(text, language: .english) == text)
    }

    @Test func cueWithNothingMeaningfulAfterItIsLeftUnchanged() {
        let text = "I already told you, no wait"
        #expect(SelfCorrectionResolver.resolve(text, language: .english) == text)
    }

    @Test func doesNotTreatAmbiguousDiscourseWordsAsCorrections() {
        // "actually" mid-sentence is intentionally excluded from the cue list.
        let text = "I actually think this is right"
        #expect(SelfCorrectionResolver.resolve(text, language: .english) == text)
    }

    // MARK: - Dutch (M12)

    @Test func keepsOnlyWhatFollowsADutchCue() {
        let result = SelfCorrectionResolver.resolve("Plan een afspraak voor morgen nee wacht ik bedoel vrijdag", language: .dutch)
        #expect(result == "vrijdag")
    }

    @Test func dutchCueWithNothingMeaningfulAfterItIsLeftUnchanged() {
        let text = "Ik heb het al gezegd, nee wacht"
        #expect(SelfCorrectionResolver.resolve(text, language: .dutch) == text)
    }

    @Test func doesNotTreatAmbiguousDutchDiscourseWordsAsCorrections() {
        // Bare "eigenlijk" mid-sentence is intentionally excluded — only the
        // multi-word "of eigenlijk" cue is recognized.
        let text = "Ik vind dit eigenlijk wel een goed idee"
        #expect(SelfCorrectionResolver.resolve(text, language: .dutch) == text)
    }

    // MARK: - Unknown / other (M12)

    @Test func unknownLanguageMatchesEitherEnglishOrDutchCues() {
        #expect(SelfCorrectionResolver.resolve("Call John no wait ik bedoel Emma", language: .unknown) == "Emma")
    }

    @Test func otherLanguageSkipsResolutionEntirely() {
        let text = "Rufen Sie John an, nein warte, ich meine Emma"
        #expect(SelfCorrectionResolver.resolve(text, language: .other) == text)
    }
}
