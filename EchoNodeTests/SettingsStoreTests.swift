@testable import EchoNode
import Foundation
import Testing

@MainActor
struct SettingsStoreTests {
    /// A throwaway UserDefaults suite so tests never touch real preferences.
    private func makeDefaults() -> UserDefaults {
        let suiteName = "test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        return defaults
    }

    @Test func onboardingDefaultsToNotCompleted() {
        let store = SettingsStore(defaults: makeDefaults())
        #expect(!store.hasCompletedOnboarding)
    }

    @Test func onboardingCompletionPersists() {
        let defaults = makeDefaults()

        let store = SettingsStore(defaults: defaults)
        store.hasCompletedOnboarding = true

        let reloaded = SettingsStore(defaults: defaults)
        #expect(reloaded.hasCompletedOnboarding)
    }

    @Test func writesUseTheExpectedKey() {
        let defaults = makeDefaults()
        let store = SettingsStore(defaults: defaults)

        store.hasCompletedOnboarding = true

        #expect(defaults.bool(forKey: SettingsStore.Keys.hasCompletedOnboarding))
    }
}
