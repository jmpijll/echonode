@testable import EchoNode
import Foundation
import Testing

@MainActor
struct HistoryInsightsTests {
    private func entry(
        text: String, bundleID: String? = "com.test.fakeapp1", duration: TimeInterval
    ) -> DictationHistoryEntry {
        DictationHistoryEntry(
            text: text, rawText: text, timestamp: Date(), targetAppBundleID: bundleID, duration: duration, engine: "parakeet"
        )
    }

    @Test func emptyHistoryProducesZeroedInsights() {
        let insights = HistoryInsights.compute(from: [])
        #expect(insights.wordCount == 0)
        #expect(insights.dictationTime == 0)
        #expect(insights.estimatedTimeSaved == 0)
        #expect(insights.perApp.isEmpty)
    }

    @Test func onlyEntriesWithRealDurationAreCounted() {
        let entries = [
            entry(text: "one two three", duration: 2), // real dictation
            entry(text: "this is a transform result with many words in it", duration: 0) // Transform/Command Mode marker
        ]
        let insights = HistoryInsights.compute(from: entries)
        #expect(insights.wordCount == 3, "the duration: 0 entry must not contribute words")
        #expect(insights.dictationTime == 2)
    }

    @Test func estimatedTimeSavedUsesTheAssumedTypingSpeed() {
        // 40 words at the assumed 40 wpm would take exactly 60s to type.
        let entries = [entry(text: Array(repeating: "word", count: 40).joined(separator: " "), duration: 10)]
        let insights = HistoryInsights.compute(from: entries)
        #expect(insights.estimatedTimeSaved == 50, "60s typing estimate minus 10s actual dictation time")
    }

    @Test func estimatedTimeSavedNeverGoesNegative() {
        // Only 2 words but a long duration — typing 2 words is far faster than 30s of dictation.
        let entries = [entry(text: "hello there", duration: 30)]
        let insights = HistoryInsights.compute(from: entries)
        #expect(insights.estimatedTimeSaved == 0)
    }

    @Test func perAppSumsWordsAndDurationForTheSameApp() {
        let entries = [
            entry(text: "one two", bundleID: "com.test.fakeapp1", duration: 1),
            entry(text: "three four five", bundleID: "com.test.fakeapp1", duration: 2)
        ]
        let insights = HistoryInsights.compute(from: entries)
        #expect(insights.perApp.count == 1)
        #expect(insights.perApp.first?.wordCount == 5)
        #expect(insights.perApp.first?.duration == 3)
    }

    @Test func perAppIsSortedByDurationDescending() {
        let entries = [
            entry(text: "a", bundleID: "com.test.fakeapp1", duration: 1),
            entry(text: "b", bundleID: "com.test.fakeapp2", duration: 5)
        ]
        let insights = HistoryInsights.compute(from: entries)
        #expect(insights.perApp.map(\.bundleID) == ["com.test.fakeapp2", "com.test.fakeapp1"])
    }

    @Test func entriesWithNoTargetAppGroupTogether() {
        let entries = [
            entry(text: "one", bundleID: nil, duration: 1), // e.g. file transcription, which has no target app
            entry(text: "two", bundleID: nil, duration: 1)
        ]
        let insights = HistoryInsights.compute(from: entries)
        #expect(insights.perApp.count == 1)
        #expect(insights.perApp.first?.bundleID == nil)
        #expect(insights.perApp.first?.wordCount == 2)
    }

    @Test func unresolvableBundleIDFallsBackToTheIdentifierItself() {
        let entries = [entry(text: "one two", bundleID: "com.test.fakeapp1", duration: 1)]
        let insights = HistoryInsights.compute(from: entries)
        #expect(insights.perApp.first?.displayName == "com.test.fakeapp1")
    }
}
