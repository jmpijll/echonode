@testable import EchoNode
import Foundation
import Testing

struct RecordingElapsedTests {
    @Test(arguments: HUDTimerStyle.allCases)
    func theTimerStaysHiddenUntilTheThreshold(style: HUDTimerStyle) {
        #expect(RecordingElapsed.text(elapsed: 0, style: style) == nil)
        #expect(RecordingElapsed.text(elapsed: RecordingElapsed.threshold - 0.01, style: style) == nil)
        #expect(RecordingElapsed.text(elapsed: RecordingElapsed.threshold, style: style) != nil)
        #expect(RecordingElapsed.text(elapsed: 600, style: style) != nil)
    }

    @Test func theThresholdIsTenSeconds() {
        #expect(RecordingElapsed.threshold == 10)
    }

    @Test func nonsenseTimesShowNothing() {
        #expect(RecordingElapsed.text(elapsed: .nan, style: .trailingClock) == nil)
        #expect(RecordingElapsed.text(elapsed: .infinity, style: .trailingClock) == nil)
        #expect(RecordingElapsed.text(elapsed: -5, style: .trailingClock) == nil)
    }

    @Test func theClockReadsMinutesAndSeconds() {
        #expect(RecordingElapsed.clock(seconds: 10) == "0:10")
        #expect(RecordingElapsed.clock(seconds: 65) == "1:05")
        #expect(RecordingElapsed.clock(seconds: 600) == "10:00")
        #expect(RecordingElapsed.clock(seconds: 3723) == "1:02:03")
    }

    @Test func bothClockStylesReadTheSame() {
        #expect(RecordingElapsed.text(elapsed: 47.9, style: .trailingClock) == "0:47")
        #expect(RecordingElapsed.text(elapsed: 47.9, style: .leadingClock) == "0:47")
    }

    @Test func theWordsStyleShowsWholeSecondsAndDiffersFromTheClock() throws {
        let words = try #require(RecordingElapsed.text(elapsed: 65, style: .trailingBadgeWords, locale: Locale(identifier: "en")))
        #expect(words != RecordingElapsed.clock(seconds: 65))
        #expect(words.contains("5"))
    }

    @Test func dutchSpellsOutMinutesWhereTheNarrowFormReadsAsMetres() {
        let english = RecordingElapsed.words(seconds: 66, locale: Locale(identifier: "en"))
        let dutch = RecordingElapsed.words(seconds: 66, locale: Locale(identifier: "nl"))
        #expect(!english.contains("min"))
        #expect(dutch.contains("min"))
        #expect(dutch != english)
        #expect(RecordingElapsed.words(seconds: 48, locale: Locale(identifier: "nl_BE")).contains("sec"))
    }

    @Test func theSpokenFormIsNeverEmpty() {
        #expect(!RecordingElapsed.spoken(elapsed: 0).isEmpty)
        #expect(!RecordingElapsed.spoken(elapsed: 125.4).isEmpty)
    }

    @Test func theShippedDesignUsesTheRoundIconButtonAndTheWordsBadge() {
        #expect(HUDDesign.standard == HUDDesign(action: .icon, timer: .trailingBadgeWords))
    }

    @Test func theRoundButtonIsAtLeastTheMinimumPointerTarget() {
        #expect(RecordingHUDMetrics.actionIconDiameter >= 24)
    }
}
