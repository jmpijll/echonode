@testable import EchoNode
import Foundation
import Testing

@MainActor
struct DictationCoachInsightsTests {
    private func entry(rawText: String, timestamp: Date, duration: TimeInterval = 10) -> DictationHistoryEntry {
        DictationHistoryEntry(
            text: rawText, rawText: rawText, timestamp: timestamp, targetAppBundleID: nil, duration: duration, engine: "parakeet"
        )
    }

    @Test func emptyHistoryProducesZeroedTrendsAndNoWords() {
        let insights = DictationCoachInsights.compute(from: [])
        #expect(insights.fillerWordRate.current == 0)
        #expect(insights.fillerWordRate.previous == nil)
        #expect(insights.selfCorrectionRate.current == 0)
        #expect(insights.pace.current == 0)
        #expect(insights.topCorrectedWords.isEmpty)
    }

    @Test func fillerWordRateCountsPerHundredWordsInTheCurrentWindow() {
        let now = Date()
        // 10 words, 1 filler ("um") -> 10 per 100 words.
        let entries = [entry(rawText: "um one two three four five six seven eight nine", timestamp: now)]
        let insights = DictationCoachInsights.compute(from: entries, now: now)
        #expect(insights.fillerWordRate.current == 10)
        #expect(insights.fillerWordRate.previous == nil, "no entries in the prior 30-day window")
    }

    @Test func previousWindowPopulatesOnceThereIsOlderHistory() {
        let now = Date()
        let thirtyOneDaysAgo = now.addingTimeInterval(-31 * 24 * 60 * 60)
        let entries = [
            entry(rawText: "um one two three four five six seven eight nine", timestamp: now), // current: 10/100
            entry(rawText: "one two three four five six seven eight nine ten", timestamp: thirtyOneDaysAgo) // previous: 0/100
        ]
        let insights = DictationCoachInsights.compute(from: entries, now: now)
        #expect(insights.fillerWordRate.current == 10)
        #expect(insights.fillerWordRate.previous == 0)
    }

    @Test func percentChangeIsNilWithoutAPriorWindow() {
        let trend = DictationCoachInsights.Trend(current: 5, previous: nil)
        #expect(trend.percentChange == nil)
    }

    @Test func percentChangeIsNilWhenThePriorWindowWasExactlyZero() {
        // A change *from* zero is undefined, not "infinite%."
        let trend = DictationCoachInsights.Trend(current: 5, previous: 0)
        #expect(trend.percentChange == nil)
    }

    @Test func percentChangeReflectsARealDrop() {
        let trend = DictationCoachInsights.Trend(current: 8, previous: 10)
        #expect(trend.percentChange == -20)
    }

    @Test func entriesOlderThanSixtyDaysDoNotAffectEitherWindow() {
        let now = Date()
        let ancient = now.addingTimeInterval(-90 * 24 * 60 * 60)
        let entries = [entry(rawText: "um one two three", timestamp: ancient)]
        let insights = DictationCoachInsights.compute(from: entries, now: now)
        #expect(insights.fillerWordRate.current == 0)
        #expect(insights.fillerWordRate.previous == nil)
    }

    @Test func zeroDurationEntriesAreExcludedSameAsHistoryInsights() {
        let now = Date()
        let entries = [entry(rawText: "um one two three", timestamp: now, duration: 0)]
        let insights = DictationCoachInsights.compute(from: entries, now: now)
        #expect(insights.pace.current == 0)
    }

    @Test func paceIsWordsPerMinuteOfRealDuration() {
        let now = Date()
        // 10 words in 30 seconds -> 20 words/min.
        let entries = [entry(rawText: "one two three four five six seven eight nine ten", timestamp: now, duration: 30)]
        let insights = DictationCoachInsights.compute(from: entries, now: now)
        #expect(insights.pace.current == 20)
    }

    @Test func topCorrectedWordsAggregatesAcrossAllOfHistoryNotJustTheWindow() {
        let now = Date()
        let old = now.addingTimeInterval(-90 * 24 * 60 * 60)
        let entries = [
            entry(rawText: "call John no wait call Sarah", timestamp: now),
            entry(rawText: "call John no wait call Emma", timestamp: old)
        ]
        let insights = DictationCoachInsights.compute(from: entries, now: now)
        #expect(insights.topCorrectedWords.first?.word == "john")
        #expect(insights.topCorrectedWords.first?.count == 2)
    }

    @Test func topCorrectedWordsIsSortedMostFrequentFirst() {
        // "sarah" is the word right before the cue three times; "tom" only once.
        let now = Date()
        let entries = [
            entry(rawText: "call Sarah no wait call John", timestamp: now),
            entry(rawText: "call Sarah no wait call Emma", timestamp: now),
            entry(rawText: "call Sarah no wait call Anna", timestamp: now),
            entry(rawText: "call Tom no wait call Bob", timestamp: now)
        ]
        let insights = DictationCoachInsights.compute(from: entries, now: now)
        #expect(insights.topCorrectedWords.first?.word == "sarah")
        #expect(insights.topCorrectedWords.first?.count == 3)
    }

    @Test func nextWindowChangeIsWhenTheEarliestEntryLeavesTheCurrentWindow() throws {
        let now = Date()
        let day: TimeInterval = 24 * 60 * 60
        let entries = [
            entry(rawText: "one two", timestamp: now.addingTimeInterval(-5 * day)),
            entry(rawText: "three four", timestamp: now.addingTimeInterval(-20 * day))
        ]
        let change = try #require(DictationCoachInsights.nextWindowChange(in: entries, after: now))
        #expect(change == now.addingTimeInterval(10 * day))
    }

    @Test func nextWindowChangeIsNilOnceEveryEntryIsPastBothWindows() {
        let now = Date()
        let entries = [entry(rawText: "one two", timestamp: now.addingTimeInterval(-61 * 24 * 60 * 60))]
        #expect(DictationCoachInsights.nextWindowChange(in: entries, after: now) == nil)
        #expect(DictationCoachInsights.nextWindowChange(in: [], after: now) == nil)
    }

    @Test func coachNeedsAMinimumNumberOfRecentDictationsToHaveEnoughData() {
        let now = Date()
        let few = (0 ..< DictationCoachInsights.minimumSampleCount - 1).map { _ in entry(rawText: "one two", timestamp: now) }
        #expect(!DictationCoachInsights.compute(from: few, now: now).hasEnoughData)

        let enough = (0 ..< DictationCoachInsights.minimumSampleCount).map { _ in entry(rawText: "one two", timestamp: now) }
        #expect(DictationCoachInsights.compute(from: enough, now: now).hasEnoughData)
    }

    @Test func dictationsOutsideTheCurrentWindowDoNotCountTowardEnoughData() {
        let now = Date()
        let old = (0 ..< 50).map { _ in entry(rawText: "one two", timestamp: now.addingTimeInterval(-40 * 24 * 60 * 60)) }
        #expect(!DictationCoachInsights.compute(from: old, now: now).hasEnoughData)
    }
}
