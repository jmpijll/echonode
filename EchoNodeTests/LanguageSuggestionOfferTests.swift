@testable import EchoNode
import Foundation
import Testing

@MainActor
private final class SuggestionHarness {
    let appState = AppState()
    let defaults: UserDefaults
    let settings: SettingsStore
    let clock = ManualClock()
    let offeredAt = Date(timeIntervalSince1970: 1_800_000_000)
    private(set) var presented = 0
    private(set) var dismissed = 0
    private(set) var flashes: [HUDFlash] = []
    private(set) var offer: LanguageSuggestionOffer!

    init() {
        let suiteName = "test.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        settings = SettingsStore(defaults: defaults)
        settings.dictationLanguage = DictationLanguage(isoCode: "en")
        let offeredAt = offeredAt
        offer = LanguageSuggestionOffer(
            appState: appState, settings: settings, clock: clock, now: { offeredAt },
            present: { [unowned self] in presented += 1 }, dismissPill: { [unowned self] in dismissed += 1 },
            flash: { [unowned self] in flashes.append($0) }
        )
    }

    func suggestGerman() {
        offer.offer(LanguageSuggestion(language: DictationLanguage(isoCode: "de")))
    }

    func settle() async {
        for _ in 0 ..< 5 {
            await Task.yield()
        }
    }
}

@MainActor
struct LanguageSuggestionOfferTests {
    @Test func offeringShowsThePillAndRecordsTheDay() {
        let harness = SuggestionHarness()
        harness.suggestGerman()

        #expect(harness.presented == 1)
        #expect(harness.appState.languageSuggestion != nil)
        #expect(harness.settings.lastLanguageSuggestionDates["de"] == harness.offeredAt)
        #expect(harness.offer.isOffering)
    }

    @Test func switchingSetsTheLanguageForEveryFollowingDictation() throws {
        let harness = SuggestionHarness()
        harness.settings.dictationLanguage = DictationLanguage(isoCode: "en")
        harness.suggestGerman()

        let prompt = try #require(harness.appState.languageSuggestion)
        prompt.switchLanguage()

        #expect(harness.settings.dictationLanguage == DictationLanguage(isoCode: "de"))
        #expect(harness.appState.languageSuggestion == nil)
        #expect(harness.flashes == [.languageSwitched(DictationLanguage(isoCode: "de").displayName)])
        #expect(!harness.offer.isOffering)
    }

    @Test func dontSuggestTurnsTheOffersOffForGood() throws {
        let harness = SuggestionHarness()
        harness.suggestGerman()

        let prompt = try #require(harness.appState.languageSuggestion)
        prompt.disableSuggestions()

        #expect(!harness.settings.languageSuggestionEnabled)
        #expect(harness.flashes == [.languageSuggestionsOff])
        // Persisted, so it survives a relaunch.
        #expect(!SettingsStore(defaults: harness.defaults).languageSuggestionEnabled)
    }

    @Test func theOfferLapsesAfterItsWindow() async {
        let harness = SuggestionHarness()
        harness.suggestGerman()
        while !harness.clock.hasSleepers {
            await Task.yield()
        }

        harness.clock.advance(by: LanguageSuggestionOffer.window)
        await harness.settle()

        #expect(harness.dismissed == 1)
        #expect(harness.appState.languageSuggestion == nil)
    }

    @Test func aLapsedOfferLeavesAnActiveRecordingAlone() async {
        let harness = SuggestionHarness()
        harness.suggestGerman()
        while !harness.clock.hasSleepers {
            await Task.yield()
        }
        harness.appState.transition(to: .recording)

        harness.clock.advance(by: LanguageSuggestionOffer.window)
        await harness.settle()

        #expect(harness.dismissed == 0)
        #expect(harness.appState.languageSuggestion == nil)
    }

    @Test func withdrawingDropsTheOfferWithoutHidingThePill() {
        let harness = SuggestionHarness()
        harness.suggestGerman()

        harness.offer.withdraw()

        #expect(harness.appState.languageSuggestion == nil)
        #expect(harness.dismissed == 0, "whatever took the pill over hides it itself")
    }

    @Test func aBusyAppNeverShowsTheOffer() {
        let harness = SuggestionHarness()
        harness.appState.transition(to: .recording)

        harness.suggestGerman()

        #expect(harness.presented == 0)
        #expect(harness.appState.languageSuggestion == nil)
        #expect(harness.settings.lastLanguageSuggestionDates["de"] == nil, "nothing was shown, so the day is not used up")
    }

    @Test func aSecondOfferReplacesTheFirst() throws {
        let harness = SuggestionHarness()
        harness.suggestGerman()
        let stale = try #require(harness.appState.languageSuggestion)
        harness.offer.offer(LanguageSuggestion(language: DictationLanguage(isoCode: "fr")))
        stale.switchLanguage()
        stale.disableSuggestions()
        #expect(harness.settings.languageSuggestionEnabled)

        let prompt = try #require(harness.appState.languageSuggestion)
        prompt.switchLanguage()

        #expect(harness.settings.dictationLanguage == DictationLanguage(isoCode: "fr"))
    }
}
