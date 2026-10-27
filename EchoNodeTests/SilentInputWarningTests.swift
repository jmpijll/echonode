import AppKit
@testable import EchoNode
import Testing

struct SilentInputWarningTests {
    private let longName = "Alex’s AirPods Pro with Spatial Audio Edition"
    /// 28 family emoji: each is one Character but several scalars and very wide.
    private let emojiName = String(repeating: "👨‍👩‍👧‍👦", count: 28)

    @Test func aLongNameLosesItsMiddleAndKeepsBothEnds() {
        let short = SilentInputWarning.middleTruncated(longName, to: 28)
        #expect(short.count == 28)
        #expect(short.hasPrefix("Alex’s Air"))
        #expect(short.hasSuffix("Audio Edition"))
        #expect(short.contains("…"))
    }

    @Test func aNameThatFitsIsLeftAlone() {
        #expect(SilentInputWarning.middleTruncated("MacBook Pro Microphone", to: 28) == "MacBook Pro Microphone")
        #expect(SilentInputWarning.middleTruncated("", to: 28) == "")
    }

    @Test func noNameFallsBackToTheGenericWarning() {
        #expect(SilentInputWarning.message(deviceName: nil) == SilentInputWarning.message(deviceName: ""))
        let fitted = SilentInputWarning.message(deviceName: nil, fittingWidth: 10) { CGFloat($0.count) }
        #expect(fitted == SilentInputWarning.message(deviceName: nil))
    }

    // MARK: - Fitting a width

    /// One point per character, so the expected cut is easy to read.
    private func countWidth(_ text: String) -> CGFloat {
        CGFloat(text.count)
    }

    @Test func aMessageThatFitsIsNotShortened() {
        let full = SilentInputWarning.message(deviceName: longName)
        #expect(SilentInputWarning.message(deviceName: longName, fittingWidth: 500, measure: countWidth) == full)
    }

    @Test func aLongNameIsCutToTheWidestMessageThatFits() {
        let full = SilentInputWarning.message(deviceName: longName)
        let budget = CGFloat(full.count - 10)
        let fitted = SilentInputWarning.message(deviceName: longName, fittingWidth: budget, measure: countWidth)
        #expect(countWidth(fitted) <= budget)
        #expect(countWidth(fitted) >= budget - 1, "nothing was cut that did not have to be")
        #expect(fitted.contains("…"))
        #expect(fitted.contains("Alex"))
        #expect(fitted.contains("Edition"))
    }

    @Test func aBudgetNothingFitsInStillGivesAShortMessage() {
        let fitted = SilentInputWarning.message(deviceName: longName, fittingWidth: 1, measure: countWidth)
        #expect(fitted.contains("…"))
        #expect(fitted.count < SilentInputWarning.message(deviceName: longName).count)
    }

    @Test(arguments: [CGFloat(1920), 1440, 800, 320])
    func emojiAndVeryLongNamesFitTheBudgetForTheScreenWithTheRealFont(screenWidth: CGFloat) {
        let budget = RecordingHUDMetrics.silentMessageWidth(screenWidth: screenWidth)
        for name in [emojiName, String(repeating: "W", count: 400), longName] {
            let fitted = SilentInputWarning.message(deviceName: name, fittingWidth: budget, measure: HUDTextMetrics.calloutWidth)
            #expect(HUDTextMetrics.calloutWidth(fitted) <= budget)
        }
    }

    @Test func theBudgetKeepsThePillOnTheScreen() {
        for screenWidth in [CGFloat(1920), 1440, 800, 400] {
            let pill = RecordingHUDMetrics.silentMessageWidth(screenWidth: screenWidth) + RecordingHUDMetrics.silentRowReservedWidth
            #expect(pill <= RecordingHUDMetrics.maximumWidth)
            #expect(pill <= max(screenWidth - RecordingHUDMetrics.screenMargin, 120 + RecordingHUDMetrics.silentRowReservedWidth))
        }
    }
}
