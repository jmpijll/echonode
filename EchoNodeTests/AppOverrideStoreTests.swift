@testable import EchoNode
import SwiftData
import Testing

@MainActor
struct AppOverrideStoreTests {
    private func makeContainer() throws -> ModelContainer {
        try ModelContainer(for: AppOverride.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    }

    @Test func unoverriddenBundleIDIsNotDisabled() throws {
        let container = try makeContainer()
        let store = AppOverrideStore(context: container.mainContext)

        #expect(!store.isDisabled(bundleID: "com.apple.TextEdit"))
    }

    @Test func nilBundleIDIsNeverDisabled() throws {
        let container = try makeContainer()
        let store = AppOverrideStore(context: container.mainContext)
        store.update(bundleID: "com.apple.TextEdit") { $0.isDisabled = true }

        #expect(!store.isDisabled(bundleID: nil))
    }

    @Test func disablingAnAppIsReflected() throws {
        let container = try makeContainer()
        let store = AppOverrideStore(context: container.mainContext)

        store.update(bundleID: "com.example.game") { $0.isDisabled = true }

        #expect(store.isDisabled(bundleID: "com.example.game"))
    }

    @Test func unoverriddenFieldsFallBackToTheGlobalValue() throws {
        let container = try makeContainer()
        let store = AppOverrideStore(context: container.mainContext)
        store.update(bundleID: "com.apple.mail") { $0.isDisabled = true }

        #expect(store.cleanupIntensity(forBundleID: "com.apple.mail", fallback: .standard) == .standard)
        #expect(store.transcriptionEngine(forBundleID: "com.apple.mail", fallback: .parakeet) == .parakeet)
        #expect(store.language(forBundleID: "com.apple.mail", fallback: .auto) == .auto)
    }

    @Test func cleanupIntensityOverrideWins() throws {
        let container = try makeContainer()
        let store = AppOverrideStore(context: container.mainContext)

        store.update(bundleID: "com.apple.mail") { $0.cleanupIntensity = CleanupIntensity.aggressive.rawValue }

        #expect(store.cleanupIntensity(forBundleID: "com.apple.mail", fallback: .standard) == .aggressive)
    }

    @Test func transcriptionEngineOverrideWins() throws {
        let container = try makeContainer()
        let store = AppOverrideStore(context: container.mainContext)

        store.update(bundleID: "com.apple.mail") { $0.transcriptionEngine = TranscriptionEngineKind.whisper.rawValue }

        #expect(store.transcriptionEngine(forBundleID: "com.apple.mail", fallback: .parakeet) == .whisper)
    }

    @Test func languageOverrideToASpecificLanguageWins() throws {
        let container = try makeContainer()
        let store = AppOverrideStore(context: container.mainContext)

        store.update(bundleID: "com.apple.mail") {
            $0.hasLanguageOverride = true
            $0.languageISOCode = "de"
        }

        #expect(store.language(forBundleID: "com.apple.mail", fallback: .auto).isoCode == "de")
    }

    @Test func languageOverrideToExplicitAutoIsDistinctFromNoOverride() throws {
        let container = try makeContainer()
        let store = AppOverrideStore(context: container.mainContext)
        let german = DictationLanguage(isoCode: "de")

        store.update(bundleID: "com.apple.mail") {
            $0.hasLanguageOverride = true
            $0.languageISOCode = nil
        }

        #expect(store.language(forBundleID: "com.apple.mail", fallback: german) == .auto)
    }

    @Test func deleteRemovesAnOverride() throws {
        let container = try makeContainer()
        let store = AppOverrideStore(context: container.mainContext)
        store.update(bundleID: "com.example.game") { $0.isDisabled = true }
        let created = try #require(store.allOverrides().first { $0.bundleID == "com.example.game" })

        store.delete(created)

        #expect(!store.isDisabled(bundleID: "com.example.game"))
        #expect(store.allOverrides().isEmpty)
    }

    @Test func blankBundleIDIsIgnored() throws {
        let container = try makeContainer()
        let store = AppOverrideStore(context: container.mainContext)

        store.update(bundleID: "   ") { $0.isDisabled = true }

        #expect(store.allOverrides().isEmpty)
    }
}
