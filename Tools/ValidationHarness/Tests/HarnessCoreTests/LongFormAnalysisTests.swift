import Foundation
@testable import HarnessCore
import Testing

private func words(_ text: String) -> [String] {
    text.split(separator: " ").map(String.init)
}

@Test func anExactTranscriptHasNoErrors() {
    let ref = words("the quick brown fox")
    let ops = LongFormAnalysis.align(ref: ref, hyp: ref)
    #expect(LongFormAnalysis.errorsPerReferenceWord(ref: ref, ops: ops) == [0, 0, 0, 0])
}

@Test func errorsLandOnTheirOwnReferenceWord() {
    let ref = words("one two three four five")
    let hyp = words("one too three five")
    let errors = LongFormAnalysis.errorsPerReferenceWord(ref: ref, ops: LongFormAnalysis.align(ref: ref, hyp: hyp))
    #expect(errors == [0, 1, 0, 1, 0])
}

@Test func anInsertionIsChargedToTheFollowingWord() {
    let ref = words("one two three")
    let hyp = words("one extra two three")
    let errors = LongFormAnalysis.errorsPerReferenceWord(ref: ref, ops: LongFormAnalysis.align(ref: ref, hyp: hyp))
    #expect(errors == [0, 1, 0])
}

@Test func aRepeatedWordIsADuplicate() {
    let ref = words("we met at the station on monday")
    let hyp = words("we met at the the station on monday")
    let damage = LongFormAnalysis.damage(ref: ref, hyp: hyp, ops: LongFormAnalysis.align(ref: ref, hyp: hyp))
    #expect(damage.duplicates.count == 1)
    #expect(damage.duplicates.first?.words == ["the"])
    #expect(damage.drops.isEmpty)
}

@Test func aRepeatedPhraseAtAWindowSeamIsADuplicate() {
    let ref = words("the old bridge crosses the river near the village")
    let hyp = words("the old bridge crosses the river crosses the river near the village")
    let damage = LongFormAnalysis.damage(ref: ref, hyp: hyp, ops: LongFormAnalysis.align(ref: ref, hyp: hyp))
    #expect(damage.duplicates.count == 1)
    #expect(damage.duplicates.first?.length == 3)
}

@Test func anInsertedWordThatRepeatsNothingIsNotADuplicate() {
    let ref = words("a b c d")
    let hyp = words("a b zebra c d")
    let damage = LongFormAnalysis.damage(ref: ref, hyp: hyp, ops: LongFormAnalysis.align(ref: ref, hyp: hyp))
    #expect(damage.duplicates.isEmpty)
}

@Test func threeMissingWordsInARowAreADropButTwoAreNot() {
    let ref = words("one two three four five six seven")
    let threeGone = words("one two six seven")
    let dropped = LongFormAnalysis.damage(ref: ref, hyp: threeGone, ops: LongFormAnalysis.align(ref: ref, hyp: threeGone))
    #expect(dropped.drops.count == 1)
    #expect(dropped.drops.first?.length == 3)

    let twoGone = words("one two three six seven")
    let short = LongFormAnalysis.damage(ref: ref, hyp: twoGone, ops: LongFormAnalysis.align(ref: ref, hyp: twoGone))
    #expect(short.drops.isEmpty)
}

@Test func recordingsAreCappedAtThreeMinutesAndNeverShareAClip() throws {
    // Uses the real FLEURS manifest when it has been fetched; nothing to check otherwise.
    let plans = try LongFormCorpus.plans(language: "en", limit: nil) { _ in 12 }
    var seen = Set<String>()
    for plan in plans {
        #expect(plan.clips.count * 12 <= Int(LongFormCorpus.maximumSeconds) + 12)
        for clip in plan.clips {
            #expect(seen.insert(clip.id).inserted)
        }
    }
}

@Test func assemblyIsDeterministicAndPlacesEachClip() {
    let item = { (id: String) in
        FleursItem(id: id, language: "en", audioURL: URL(fileURLWithPath: "/dev/null"), reference: "hello there")
    }
    let plan = LongFormCorpus.Plan(id: "en-long-01", language: "en", clips: [item("a"), item("b"), item("c")])
    let samples = [[Float](repeating: 0.1, count: 16000), [Float](repeating: 0.2, count: 32000), [Float](repeating: 0.3, count: 8000)]
    let first = LongFormCorpus.assemble(plan, condition: "gap", samples: samples)
    let second = LongFormCorpus.assemble(plan, condition: "gap", samples: samples)
    #expect(first.audio == second.audio)
    #expect(first.clips.map(\.startSeconds) == second.clips.map(\.startSeconds))
    #expect(first.clips[0].startSeconds == 0)
    #expect(first.clips[1].startSeconds >= 1.5)
    #expect(first.clips[1].startSeconds <= 2.0)

    let tight = LongFormCorpus.assemble(plan, condition: "tight", samples: samples)
    #expect(tight.audio.count == 56000)
    #expect(tight.clips[1].startSeconds == 1.0)
}

@Test func aClipWhoseControlFailedIsLeftOutOfTheLongVersusAloneFigures() {
    func clip(_ id: String, start: Double, alone: String, error: String? = nil) -> LongFormClip {
        LongFormClip(
            id: id, startSeconds: start, endSeconds: start + 2, reference: "one two three",
            aloneTranscript: alone, aloneError: error
        )
    }
    let record = LongFormRecord(
        id: "en-long-01-gap", language: "en", condition: "gap", audioSeconds: 5, elapsedSeconds: 1,
        clips: [clip("a", start: 0, alone: "one two three"), clip("b", start: 3, alone: "", error: "boom")],
        transcript: "one two three one too three"
    )

    let stats = LongFormStats.analyze(record, stripUnknown: false)

    #expect(stats.excludedClips == 1)
    #expect(stats.comparedWords == 3)
    #expect(stats.referenceWords == 6)
    // The second clip's one error in the long text is not charged against a control that does not exist.
    #expect(stats.longErrors == 0)
    #expect(stats.aloneErrors == 0)
}
