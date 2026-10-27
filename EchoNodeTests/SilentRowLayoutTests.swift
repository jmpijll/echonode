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

    /// The app's own text in `locale`, whatever language this machine is set to.
    private static func catalog(_ locale: String) -> Bundle {
        Bundle.main.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)) ?? .main
    }

    private func commandLabel(_ locale: String) -> String {
        Self.catalog(locale).localizedString(forKey: "Command", value: nil, table: nil)
    }

    private func plan(
        _ name: String?, _ mode: HUDMode, screen: CGFloat, locale: String, elapsed: TimeInterval? = nil
    ) -> SilentRowLayout.Plan {
        SilentRowLayout.plan(
            deviceName: name,
            context: SilentRowLayout.Context(
                mode: mode, elapsed: elapsed ?? longRecording, timerStyle: .trailingBadgeWords, screenWidth: screen,
                locale: Locale(identifier: locale), commandLabel: commandLabel(locale)
            ),
            measure: measure
        )
    }

    private func row(_ plan: SilentRowLayout.Plan, _ mode: HUDMode, locale: String) -> SilentRowLayout.Row {
        SilentRowLayout.Row(
            message: plan.message, timerText: plan.timerText, timerStyle: plan.timer, mode: mode, commandLabel: commandLabel(locale)
        )
    }

    private func width(of plan: SilentRowLayout.Plan, _ mode: HUDMode, locale: String = "en") -> CGFloat {
        SilentRowLayout.width(of: row(plan, mode, locale: locale), measure: measure)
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
            #expect(width(of: plan, mode, locale: locale) <= SilentRowLayout.availableWidth(screenWidth: screen))
        }
    }

    @Test(arguments: scenarios)
    func theButtonAndTheCancelSlotAreCountedEvenWhenNothingElseFits(scenario: Scenario) {
        let (screen, locale, mode) = (scenario.screen, scenario.locale, scenario.mode)
        let plan = plan(emojiName, mode, screen: screen, locale: locale)
        let bare = SilentRowLayout.width(
            of: SilentRowLayout.Row(message: "", timerText: nil, timerStyle: nil, mode: mode, commandLabel: commandLabel(locale)),
            measure: measure
        )
        #expect(bare >= SilentRowLayout.padding + RecordingHUDMetrics.actionIconDiameter + SilentRowLayout.cancelSlot)
        #expect(width(of: plan, mode, locale: locale) >= bare)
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
            of: SilentRowLayout.Row(
                message: full,
                timerText: RecordingElapsed.text(elapsed: longRecording, style: .trailingBadgeWords, locale: Locale(identifier: "en")),
                timerStyle: .trailingBadgeWords, mode: .dictation, commandLabel: commandLabel("en")
            ),
            measure: measure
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
        #expect(width(of: plan, .command, locale: "nl") <= SilentRowLayout.availableWidth(screenWidth: 320))
    }

    @Test func tailTruncationStaysWithinTheWidth() {
        let text = String(repeating: "abcdef", count: 20)
        let cut = SilentRowLayout.tailTruncated(text, to: 100) { CGFloat($0.count) * 10 }
        #expect(cut.hasSuffix("…"))
        #expect(cut.count <= 10)
        #expect(SilentRowLayout.tailTruncated("short", to: 100) { CGFloat($0.count) * 10 } == "short")
        #expect(SilentRowLayout.tailTruncated(text, to: 0) { CGFloat($0.count) * 10 } == "…")
    }

    // MARK: - The model against the drawn pill

    /// One drawn pill from the screenshot run (`hud` and `hud-variants`, name "MacBook Pro Microphone",
    /// a 49 s recording): its language, mode and badge form, and its width in points.
    nonisolated struct Drawn: Sendable {
        enum Badge: Sendable { case hidden, compact, words }

        let locale: String
        let mode: HUDMode
        let badge: Badge
        let width: CGFloat
    }

    nonisolated static let drawn: [Drawn] = [
        Drawn(locale: "en", mode: .dictation, badge: .hidden, width: 384.5),
        Drawn(locale: "en", mode: .dictation, badge: .compact, width: 419),
        Drawn(locale: "en", mode: .dictation, badge: .words, width: 427.5),
        Drawn(locale: "en", mode: .command, badge: .hidden, width: 455.5),
        Drawn(locale: "en", mode: .command, badge: .compact, width: 490),
        Drawn(locale: "en", mode: .command, badge: .words, width: 498.5),
        Drawn(locale: "nl", mode: .dictation, badge: .hidden, width: 391.5),
        Drawn(locale: "nl", mode: .dictation, badge: .compact, width: 426),
        Drawn(locale: "nl", mode: .dictation, badge: .words, width: 449),
        Drawn(locale: "nl", mode: .command, badge: .hidden, width: 458),
        Drawn(locale: "nl", mode: .command, badge: .compact, width: 492.5),
        Drawn(locale: "nl", mode: .command, badge: .words, width: 515.5)
    ]

    /// The model may only over-estimate (or a pill could still run off the screen), and by little.
    /// Strings, labels and badge text are taken in the drawn pill's own language, not this machine's.
    @Test(arguments: drawn)
    func theModelNeverUnderestimatesTheDrawnPill(drawn: Drawn) {
        let locale = Locale(identifier: drawn.locale)
        let template = Self.catalog(drawn.locale).localizedString(forKey: "No sound from %@", value: nil, table: nil)
        let timerText: String? = switch drawn.badge {
        case .hidden: nil
        case .compact: RecordingElapsed.text(elapsed: 49, style: .trailingClock, locale: locale)
        case .words: RecordingElapsed.text(elapsed: 49, style: .trailingBadgeWords, locale: locale)
        }
        let row = SilentRowLayout.Row(
            message: String(format: template, "MacBook Pro Microphone"), timerText: timerText,
            timerStyle: drawn.badge == .words ? .trailingBadgeWords : .trailingClock, mode: drawn.mode,
            commandLabel: commandLabel(drawn.locale)
        )
        let modelled = SilentRowLayout.width(of: row, measure: measure)
        #expect(modelled >= drawn.width, "modelled \(modelled) pt against a drawn \(drawn.width) pt (\(drawn))")
        #expect(modelled <= drawn.width + 16, "modelled \(modelled) pt against a drawn \(drawn.width) pt (\(drawn))")
    }
}
