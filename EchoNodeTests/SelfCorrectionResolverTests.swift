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

    // MARK: - German (M21)

    @Test func keepsOnlyWhatFollowsAGermanCue() {
        let result = SelfCorrectionResolver.resolve("Plane ein Meeting für morgen nein warte ich meine Freitag", language: .german)
        #expect(result == "Freitag")
    }

    @Test func germanCueWithNothingMeaningfulAfterItIsLeftUnchanged() {
        let text = "Ich habe es schon gesagt, nein warte"
        #expect(SelfCorrectionResolver.resolve(text, language: .german) == text)
    }

    // MARK: - German "ich meine" possessive collision (M48)

    @Test func germanCueFiresAtTheStartOfAnUtterance() {
        let result = SelfCorrectionResolver.resolve("Ich meine, das muss nicht sein", language: .german)
        #expect(result == "das muss nicht sein")
    }

    @Test func germanCueAfterASentenceBoundaryRetainsBothSentences() {
        let result = SelfCorrectionResolver.resolve("Ruf Tom an. Ich meine, ruf Emma an", language: .german)
        #expect(result == "Ruf Tom an. Ich meine, ruf Emma an")
    }

    @Test func germanCueDoesNotFireOnThePossessiveMeineMidClause() {
        // "ich meine" here is grammatically "I [verb] my [noun]" (inverted
        // word order after a fronted "dann"), not the discourse marker —
        // stripping it would silently delete the whole sentence.
        let text = "Dann werde ich meine graue Hose anziehen"
        #expect(SelfCorrectionResolver.resolve(text, language: .german) == text)
    }

    @Test func germanCueDoesNotFireOnThePossessiveMeineAfterAWhQuestion() {
        let text = "Wie kann ich meine eigene Intelligenz fördern?"
        #expect(SelfCorrectionResolver.resolve(text, language: .german) == text)
    }

    // MARK: - French (M21)

    @Test func keepsOnlyWhatFollowsAFrenchCue() {
        let result = SelfCorrectionResolver.resolve("Réserve une réunion pour demain non attends je veux dire vendredi", language: .french)
        #expect(result == "vendredi")
    }

    @Test func frenchCueWithNothingMeaningfulAfterItIsLeftUnchanged() {
        let text = "Je l'ai déjà dit, non attends"
        #expect(SelfCorrectionResolver.resolve(text, language: .french) == text)
    }

    // MARK: - Spanish (M21)

    @Test func keepsOnlyWhatFollowsASpanishCue() {
        let result = SelfCorrectionResolver.resolve("Programa una reunión para mañana no espera quiero decir viernes", language: .spanish)
        #expect(result == "viernes")
    }

    @Test func spanishCueWithNothingMeaningfulAfterItIsLeftUnchanged() {
        let text = "Ya lo dije, no espera"
        #expect(SelfCorrectionResolver.resolve(text, language: .spanish) == text)
    }

    // MARK: - Unknown / other (M12)

    @Test func unknownLanguageMatchesEitherEnglishOrDutchCues() {
        #expect(SelfCorrectionResolver.resolve("Call John no wait ik bedoel Emma", language: .unknown) == "Emma")
    }

    @Test func unknownLanguageDoesNotMatchGermanFrenchOrSpanishCues() {
        // .unknown deliberately stays English+Dutch only (M21).
        let text = "Rufen Sie John an, nein warte, ich meine Emma"
        #expect(SelfCorrectionResolver.resolve(text, language: .unknown) == text)
    }

    @Test func otherLanguageSkipsResolutionEntirely() {
        let text = "Rufen Sie John an, nein warte, ich meine Emma"
        #expect(SelfCorrectionResolver.resolve(text, language: .other) == text)
    }

    // MARK: - correctedWords (M55, Dictation Coach)

    @Test func correctedWordsCatchesTheWordRightBeforeTheCue() {
        let words = SelfCorrectionResolver.correctedWords(
            in: "Set up a meeting for Tuesday no wait I mean Thursday", language: .english
        )
        #expect(words == ["tuesday"])
    }

    @Test func correctedWordsReturnsOneEntryPerCueWhenSeveralAppear() {
        let words = SelfCorrectionResolver.correctedWords(in: "Call John no wait call Sarah, sorry I mean call Emma", language: .english)
        #expect(words == ["john", "sarah"])
    }

    @Test func correctedWordsIsEmptyWithNoCue() {
        #expect(SelfCorrectionResolver.correctedWords(in: "This is a perfectly normal sentence", language: .english).isEmpty)
    }

    @Test func correctedWordsIsEmptyWhenTheCueIsTheVeryFirstThingSaid() {
        // Nothing precedes the cue to extract a "before" word from.
        #expect(SelfCorrectionResolver.correctedWords(in: "No wait, I mean Friday", language: .english).isEmpty)
    }

    @Test func correctedWordsIsLowercasedForStableAggregation() {
        let words = SelfCorrectionResolver.correctedWords(in: "Call John no wait call Sarah", language: .english)
        #expect(words == ["john"])
    }

    @Test func correctedWordsWorksForDutch() {
        let words = SelfCorrectionResolver.correctedWords(
            in: "Plan een afspraak voor dinsdag nee wacht ik bedoel vrijdag", language: .dutch
        )
        #expect(words == ["dinsdag"])
    }
}
