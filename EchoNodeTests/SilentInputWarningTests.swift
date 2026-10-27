@testable import EchoNode
import Testing

struct SilentInputWarningTests {
    private let longName = "Alex’s AirPods Pro with Spatial Audio Edition"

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

    @Test func theDisplayedMessageUsesTheShortNameAndTheFullOneKeepsEverything() {
        let shortened = SilentInputWarning.message(deviceName: longName, shortened: true)
        let full = SilentInputWarning.message(deviceName: longName)
        #expect(full.contains(longName))
        #expect(!shortened.contains(longName))
        #expect(shortened.count < full.count)
    }

    @Test func noNameFallsBackToTheGenericWarning() {
        #expect(SilentInputWarning.message(deviceName: nil) == SilentInputWarning.message(deviceName: ""))
        #expect(SilentInputWarning.message(deviceName: nil, shortened: true) == SilentInputWarning.message(deviceName: nil))
    }
}
