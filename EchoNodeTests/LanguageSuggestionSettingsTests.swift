@testable import EchoNode
import Foundation
import Testing

@MainActor
struct LanguageSuggestionSettingsTests {
    private func makeDefaults() -> UserDefaults {
        UserDefaults(suiteName: "test.\(UUID().uuidString)")!
    }

    @Test func languageSuggestionsDefaultToOnAndUnoffered() {
        let store = SettingsStore(defaults: makeDefaults())
        #expect(store.languageSuggestionEnabled)
        #expect(store.lastLanguageSuggestionDates.isEmpty)
    }

    @Test func turningLanguageSuggestionsOffPersists() {
        let defaults = makeDefaults()
        let store = SettingsStore(defaults: defaults)

        store.languageSuggestionEnabled = false

        #expect(!SettingsStore(defaults: defaults).languageSuggestionEnabled)
    }

    @Test func recordingASuggestionPersistsTheDatePerLanguage() {
        let defaults = makeDefaults()
        let store = SettingsStore(defaults: defaults)
        let when = Date(timeIntervalSince1970: 1_800_000_000)

        store.recordLanguageSuggestion(for: "de", at: when)
        store.recordLanguageSuggestion(for: "nl", at: when.addingTimeInterval(60))

        let reloaded = SettingsStore(defaults: defaults)
        #expect(reloaded.lastLanguageSuggestionDates["de"] == when)
        #expect(reloaded.lastLanguageSuggestionDates["nl"] == when.addingTimeInterval(60))
        #expect(reloaded.lastLanguageSuggestionDates.count == 2, "the two languages are kept apart")
    }

    @Test func recordingTheSameLanguageAgainMovesItsDateForward() {
        let store = SettingsStore(defaults: makeDefaults())
        let first = Date(timeIntervalSince1970: 1_800_000_000)

        store.recordLanguageSuggestion(for: "de", at: first)
        store.recordLanguageSuggestion(for: "de", at: first.addingTimeInterval(90000))

        #expect(store.lastLanguageSuggestionDates["de"] == first.addingTimeInterval(90000))
        #expect(store.lastLanguageSuggestionDates.count == 1)
    }
}
