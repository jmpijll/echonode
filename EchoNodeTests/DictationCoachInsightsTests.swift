@testable import EchoNode
import Foundation
import Testing

@MainActor
struct DictationCoachInsightsTests {
    private func entry(
        rawText: String, timestamp: Date, duration: TimeInterval = 10, engine: String = "parakeet"
    ) -> DictationHistoryEntry {
        DictationHistoryEntry(
            text: rawText, rawText: rawText, timestamp: timestamp, targetAppBundleID: nil, duration: duration, engine: engine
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
        #expect(DictationCoachInsights.nextWindowChange(in: [DictationHistoryEntry](), after: now) == nil)
    }

    @Test func theCoachNeedsAMinimumNumberOfRecentDictationsToHaveEnoughData() {
        func snapshot(sampleCount: Int) -> InsightsSnapshot {
            InsightsSnapshot(
                insights: HistoryInsights(wordCount: 0, dictationTime: 0, estimatedTimeSaved: 0, perApp: []),
                coachSampleCount: sampleCount, validUntil: nil
            )
        }
        #expect(!snapshot(sampleCount: DictationCoachInsights.minimumSampleCount - 1).coachHasEnoughData)
        #expect(snapshot(sampleCount: DictationCoachInsights.minimumSampleCount).coachHasEnoughData)
    }

    @Test func sampleCountCountsRecentDictations() {
        let now = Date()
        let recent = (0 ..< DictationCoachInsights.minimumSampleCount).map { _ in entry(rawText: "one two", timestamp: now) }
        #expect(DictationCoachInsights.compute(from: recent, now: now).sampleCount == DictationCoachInsights.minimumSampleCount)
    }

    @Test func dictationsOutsideTheCurrentWindowDoNotCountTowardTheSampleCount() {
        let now = Date()
        let old = (0 ..< 50).map { _ in entry(rawText: "one two", timestamp: now.addingTimeInterval(-40 * 24 * 60 * 60)) }
        #expect(DictationCoachInsights.compute(from: old, now: now).sampleCount == 0)
    }

    // MARK: - Window boundaries are half-open: (start, end]

    @Test func anEntryExactlyOneWindowOldIsInThePreviousWindowNotTheCurrentOne() {
        let now = Date()
        let window = DictationCoachInsights.windowLength
        let justInside = entry(rawText: "one two three four five", timestamp: now.addingTimeInterval(-window + 1))
        let onBoundary = entry(rawText: "one two three four five", timestamp: now.addingTimeInterval(-window))
        let justOutside = entry(rawText: "one two three four five", timestamp: now.addingTimeInterval(-window - 1))

        #expect(DictationCoachInsights.compute(from: [justInside], now: now).sampleCount == 1)
        #expect(DictationCoachInsights.compute(from: [onBoundary], now: now).sampleCount == 0)
        #expect(DictationCoachInsights.compute(from: [justOutside], now: now).sampleCount == 0)

        // The on-boundary entry is in the previous window, not dropped.
        #expect(DictationCoachInsights.compute(from: [onBoundary], now: now).pace.previous != nil)
        #expect(DictationCoachInsights.compute(from: [justInside], now: now).pace.previous == nil)
    }

    @Test func anEntryExactlyTwoWindowsOldIsInNeitherWindow() {
        let now = Date()
        let window = DictationCoachInsights.windowLength
        let justInside = entry(rawText: "one two three", timestamp: now.addingTimeInterval(-2 * window + 1))
        let onBoundary = entry(rawText: "one two three", timestamp: now.addingTimeInterval(-2 * window))

        #expect(DictationCoachInsights.compute(from: [justInside], now: now).pace.previous != nil)
        #expect(DictationCoachInsights.compute(from: [onBoundary], now: now).pace.previous == nil)
    }

    /// The expiry is the instant membership flips, so a result is exactly as
    /// long-lived as it is true.
    @Test func nextWindowChangeIsTheInstantMembershipFlips() throws {
        let start = Date()
        let window = DictationCoachInsights.windowLength
        let models = [entry(rawText: "one two three", timestamp: start.addingTimeInterval(-window + 10))]
        let change = try #require(DictationCoachInsights.nextWindowChange(in: models, after: start))
        #expect(change == start.addingTimeInterval(10))

        for (offset, expectedSamples) in [(-1.0, 1), (0.0, 0), (1.0, 0)] {
            let now = change.addingTimeInterval(offset)
            #expect(DictationCoachInsights.compute(from: models, now: now).sampleCount == expectedSamples, "at change + \(offset)s")
        }
        // Asked again exactly at the boundary, the next change is the far one.
        #expect(DictationCoachInsights.nextWindowChange(in: models, after: change) == change.addingTimeInterval(window))
    }

    @Test func meetingNotesEntriesAreExcludedFromCoachMetricsAndWindowExpiries() {
        let now = Date()
        let meeting = entry(
            rawText: "um uh call John no wait call Sarah across a very long multi speaker meeting",
            timestamp: now,
            duration: 600,
            engine: "meeting"
        )
        let dictation = entry(
            rawText: "one two three four five six seven eight nine ten",
            timestamp: now,
            duration: 30,
            engine: "parakeet"
        )

        let meetingOnly = DictationCoachInsights.compute(from: [meeting], now: now)
        #expect(meetingOnly.sampleCount == 0)
        #expect(meetingOnly.fillerWordRate.current == 0)
        #expect(meetingOnly.selfCorrectionRate.current == 0)
        #expect(meetingOnly.pace.current == 0)
        #expect(meetingOnly.topCorrectedWords.isEmpty)
        #expect(DictationCoachInsights.nextWindowChange(in: [meeting], after: now) == nil)

        let combined = DictationCoachInsights.compute(from: [meeting, dictation], now: now)
        #expect(combined.sampleCount == 1)
        #expect(combined.fillerWordRate.current == 0)
        #expect(combined.selfCorrectionRate.current == 0)
        #expect(combined.pace.current == 20)
        #expect(combined.topCorrectedWords.isEmpty)
    }
}
