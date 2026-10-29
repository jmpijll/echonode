@testable import EchoNode
import Foundation
import Testing

@MainActor
struct ToneSettingsStoreTests {
    /// A throwaway UserDefaults suite so tests never touch real preferences.
    private func makeDefaults() -> UserDefaults {
        let suiteName = "test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        return defaults
    }

    @Test(arguments: [false, true])
    func unsetTonesRetainDefaultsUntilCopyEditClearsTheShipBar(usedInstall: Bool) {
        let defaults = makeDefaults()
        if usedInstall {
            defaults.set(true, forKey: SettingsStore.Keys.hasCompletedOnboarding)
        }
        let store = SettingsStore(defaults: defaults)
        for category in AppCategory.allCases {
            let expected: ToneStyle = category == .code ? .literal : .casual
            #expect(store.tone(for: category) == expected)
        }
        #expect(defaults.object(forKey: SettingsStore.Keys.toneByCategory) == nil)
    }

    @Test func partialSavedChoicesStaySeparateFromUnselectedCategories() {
        let defaults = makeDefaults()
        let saved = [AppCategory.work.rawValue: ToneStyle.formal.rawValue, AppCategory.code.rawValue: ToneStyle.casual.rawValue]
        defaults.set(saved, forKey: SettingsStore.Keys.toneByCategory)
        let store = SettingsStore(defaults: defaults)
        #expect(store.tone(for: .work) == .formal)
        #expect(store.tone(for: .code) == .casual)
        #expect(store.tone(for: .personal) == .casual)
        #expect(defaults.dictionary(forKey: SettingsStore.Keys.toneByCategory) as? [String: String] == saved)
        store.setTone(.keepMyWords, for: .personal)
        let reloaded = SettingsStore(defaults: defaults)
        #expect(reloaded.tone(for: .personal) == .keepMyWords)
        #expect(reloaded.tone(for: .work) == .formal)
        #expect(reloaded.tone(for: .code) == .casual)
    }

    @Test func copyEditIsFirstAndExistingToneRawValuesStayStable() {
        #expect(ToneStyle.allCases.first == .keepMyWords)
        #expect(ToneStyle.allCases.dropFirst().map(\.rawValue) == ["formal", "casual", "veryCasual", "excited", "literal"])
    }

    @Test(arguments: ToneStyle.allCases)
    func explicitlySavedTonesSurviveReload(tone: ToneStyle) {
        let defaults = makeDefaults()
        let saved = Dictionary(uniqueKeysWithValues: AppCategory.allCases.map { ($0.rawValue, tone.rawValue) })
        defaults.set(saved, forKey: SettingsStore.Keys.toneByCategory)
        let store = SettingsStore(defaults: defaults)
        for category in AppCategory.allCases {
            #expect(store.tone(for: category) == tone)
        }
        #expect(defaults.dictionary(forKey: SettingsStore.Keys.toneByCategory) as? [String: String] == saved)
        store.setTone(tone, for: .other)
        #expect(SettingsStore(defaults: defaults).tone(for: .other) == tone)
    }
}
