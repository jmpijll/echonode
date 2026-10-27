@testable import EchoNode
import Foundation
import Testing

struct SilentRowLayoutTests {
    /// 28 family emoji: each is one Character but several scalars and very wide.
    private let emojiName = String(repeating: "👨‍👩‍👧‍👦", count: 28)
    private let longName = "Alex’s AirPods Pro with Spatial Audio Edition"
    private let measure = HUDTextMetrics.calloutWidth
    /// 19 min 59 s: the widest the badge gets in practice (the recording stops at 20 minutes).
    private let longRecording: TimeInterval = 1199

    private func plan(
        _ name: String?, _ mode: HUDMode, screen: CGFloat, locale: String, elapsed: TimeInterval? = nil
    ) -> SilentRowLayout.Plan {
        SilentRowLayout.plan(
            deviceName: name,
            context: SilentRowLayout.Context(
                mode: mode, elapsed: elapsed ?? longRecording, timerStyle: .trailingBadgeWords, screenWidth: screen,
                locale: Locale(identifier: locale)
            ),
            measure: measure
        )
    }

    private func width(of plan: SilentRowLayout.Plan, _ mode: HUDMode) -> CGFloat {
        SilentRowLayout.width(
            message: plan.message, timerText: plan.timerText, timerStyle: plan.timer, mode: mode, measure: measure
        )
    }

    // MARK: - The whole row fits

    nonisolated struct Scenario: Sendable {
        let screen: CGFloat
        let locale: String
        let mode: HUDMode
    }

    nonisolated static let scenarios = [CGFloat(320), 800, 1440].flatMap { screen in
        ["en", "nl"].flatMap { locale in
            [HUDMode.dictation, .command].map { Scenario(screen: screen, locale: locale, mode: $0) }
        }
    }

    @Test(arguments: scenarios)
    func theWholeRowFitsTheScreenForAnyDeviceName(scenario: Scenario) {
        let (screen, locale, mode) = (scenario.screen, scenario.locale, scenario.mode)
        for name in [emojiName, String(repeating: "W", count: 400), longName, "MacBook Pro Microphone", nil] {
            let plan = plan(name, mode, screen: screen, locale: locale)
            #expect(width(of: plan, mode) <= SilentRowLayout.availableWidth(screenWidth: screen) + 0.5)
        }
    }

    @Test(arguments: scenarios)
    func theButtonAndTheCancelSlotAreCountedEvenWhenNothingElseFits(scenario: Scenario) {
        let (screen, locale, mode) = (scenario.screen, scenario.locale, scenario.mode)
        let plan = plan(emojiName, mode, screen: screen, locale: locale)
        let bare = SilentRowLayout.width(message: "", timerText: nil, timerStyle: nil, mode: mode, measure: measure)
        #expect(bare >= SilentRowLayout.padding + RecordingHUDMetrics.actionIconDiameter + SilentRowLayout.cancelSlot)
        #expect(width(of: plan, mode) >= bare)
    }

    // MARK: - What gives way, and in what order

    @Test func aRoomyScreenKeepsEverything() {
        let plan = plan("MacBook Pro Microphone", .dictation, screen: 1920, locale: "en")
        #expect(plan.message == SilentInputWarning.message(deviceName: "MacBook Pro Microphone"))
        #expect(plan.timer == .trailingBadgeWords)
        #expect(plan.timerText != nil)
    }

    @Test func theNameIsShortenedBeforeTheBadgeIsTouched() {
        // Wide enough for the badge, too narrow for the whole long name.
        let full = SilentInputWarning.message(deviceName: longName)
        let roomy = SilentRowLayout.width(
            message: full, timerText: RecordingElapsed.text(
                elapsed: longRecording,
                style: .trailingBadgeWords,
                locale: Locale(identifier: "en")
            ),
            timerStyle: .trailingBadgeWords, mode: .dictation, measure: measure
        )
        let screen = roomy - 60 + RecordingHUDMetrics.screenMargin
        let plan = plan(longName, .dictation, screen: screen, locale: "en")
        #expect(plan.message != full)
        #expect(plan.message.contains("…"))
        #expect(plan.timer == .trailingBadgeWords, "the badge stays in its words form while the name can still give")
    }

    @Test func theBadgeGoesCompactThenAwayOnceTheNameIsAsShortAsItGets() {
        let compactSeen = (300 ... 700).map { CGFloat($0) }.map { plan(emojiName, .dictation, screen: $0, locale: "en") }
        let forms = compactSeen.map(\.timer)
        // Growing the screen only ever brings parts back: hidden, then compact, then words.
        let order: [HUDTimerStyle?] = [nil, .trailingClock, .trailingBadgeWords]
        var rank = 0
        for form in forms {
            let next = order.firstIndex(of: form) ?? -1
            #expect(next >= rank)
            rank = max(rank, next)
        }
        #expect(forms.contains { $0 == nil })
        #expect(forms.contains { $0 == .trailingClock })
        #expect(compactSeen.first(where: { $0.timer == .trailingClock })?.timerText?.contains(":") == true)
    }

    @Test func onlyTheMessageItselfIsCutWhenNothingElseCanGive() {
        let plan = plan(emojiName, .command, screen: 320, locale: "nl")
        #expect(plan.timer == nil)
        #expect(plan.message.hasSuffix("…"))
        #expect(plan.message.count < SilentInputWarning.message(deviceName: "…").count)
    }

    @Test func noBadgeIsReservedBeforeTheTimerIsDue() {
        let plan = plan(longName, .dictation, screen: 1920, locale: "en", elapsed: 3)
        #expect(plan.timer == nil)
        #expect(plan.timerText == nil)
    }

    @Test func aMissingNameStillFits() {
        let plan = plan(nil, .command, screen: 320, locale: "nl")
        #expect(width(of: plan, .command) <= SilentRowLayout.availableWidth(screenWidth: 320) + 0.5)
    }

    @Test func tailTruncationStaysWithinTheWidth() {
        let text = String(repeating: "abcdef", count: 20)
        let cut = SilentRowLayout.tailTruncated(text, to: 100) { CGFloat($0.count) * 10 }
        #expect(cut.hasSuffix("…"))
        #expect(cut.count <= 10)
        #expect(SilentRowLayout.tailTruncated("short", to: 100) { CGFloat($0.count) * 10 } == "short")
        #expect(SilentRowLayout.tailTruncated(text, to: 0) { CGFloat($0.count) * 10 } == "…")
    }

    /// The pill as drawn in the screenshot run (English, "No sound from MacBook Pro Microphone"):
    /// 427.5 pt with a "48s" badge, 384.5 pt without, and 455.5 pt in Command Mode without.
    /// The model may only over-estimate, and by little, or the pill could still run off the screen.
    @Test(arguments: [
        (HUDMode.dictation, "48s" as String?, CGFloat(427.5)),
        (.dictation, nil, 384.5),
        (.command, nil, 455.5)
    ])
    func theModelNeverUnderestimatesTheDrawnPill(mode: HUDMode, badge: String?, drawn: CGFloat) {
        let message = SilentInputWarning.message(deviceName: "MacBook Pro Microphone")
        let modelled = SilentRowLayout.width(
            message: message, timerText: badge, timerStyle: badge == nil ? nil : .trailingBadgeWords, mode: mode, measure: measure
        )
        #expect(modelled >= drawn, "modelled \(modelled) pt against a drawn \(drawn) pt")
        #expect(modelled <= drawn + 14, "modelled \(modelled) pt against a drawn \(drawn) pt")
    }
}
