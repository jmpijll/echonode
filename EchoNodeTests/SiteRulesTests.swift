@testable import EchoNode
import Foundation
import SwiftData
import Testing

@MainActor
struct SiteRulesTests {
    private func makeContainer() throws -> ModelContainer {
        try ModelContainer(
            for: AppOverride.self, URLOverride.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
    }

    private func makeAppOverride(_ store: AppOverrideStore, in container: ModelContainer, bundleID: String) -> AppOverride {
        store.update(bundleID: bundleID) { _ in }
        return ((try? container.mainContext.fetch(FetchDescriptor<AppOverride>())) ?? [])
            .first { $0.bundleID == bundleID }!
    }

    // MARK: - Host normalization

    @Test(arguments: [
        ("https://mail.google.com/inbox", "mail.google.com"),
        ("http://mail.google.com/", "mail.google.com"),
        ("mail.google.com/inbox", "mail.google.com"),
        ("mail.google.com.", "mail.google.com"),
        ("  HTTPS://MAIL.GOOGLE.COM:8443/inbox?tab=1#top  ", "mail.google.com"),
        ("Gmail.com", "gmail.com")
    ])
    func normalizedHostPatternExtractsLowercasedHost(raw: String, expected: String) {
        #expect(AppOverrideStore.normalizedHostPattern(raw) == expected)
    }

    @Test(arguments: ["", "   ", "https://", "/just/a/path", "...", "not a host"])
    func normalizedHostPatternRejectsInvalidInputs(raw: String) {
        #expect(AppOverrideStore.normalizedHostPattern(raw) == nil)
    }

    @Test func updateURLOverrideNormalizesAndDeduplicatesPastedURLs() throws {
        let container = try makeContainer()
        let store = AppOverrideStore(context: container.mainContext)
        let safari = makeAppOverride(store, in: container, bundleID: "com.apple.Safari")

        store.updateURLOverride(on: safari, pattern: "https://mail.google.com/inbox") {
            $0.cleanupIntensity = CleanupIntensity.aggressive.rawValue
        }
        store.updateURLOverride(on: safari, pattern: "mail.google.com.") {
            $0.hasLanguageOverride = true
            $0.languageISOCode = "de"
        }

        #expect(safari.urlOverrides.count == 1)
        #expect(safari.urlOverrides.first?.urlPattern == "mail.google.com")
        let chatURL = "https://mail.google.com/chat"
        #expect(store.cleanupIntensity(forBundleID: "com.apple.Safari", url: chatURL, fallback: .standard) == .aggressive)
        #expect(store.language(forBundleID: "com.apple.Safari", url: chatURL, fallback: .auto).isoCode == "de")
    }

    // MARK: - Multi-rule per-property inheritance

    @Test func subdomainRuleInheritsUnsetPropertiesFromParentDomainRule() throws {
        let container = try makeContainer()
        let store = AppOverrideStore(context: container.mainContext)
        let safari = makeAppOverride(store, in: container, bundleID: "com.apple.Safari")

        store.update(bundleID: "com.apple.Safari") {
            $0.isDisabled = false
            $0.cleanupIntensity = CleanupIntensity.light.rawValue
            $0.transcriptionEngine = TranscriptionEngineKind.appleSpeech.rawValue
            $0.hasLanguageOverride = true
            $0.languageISOCode = "fr"
        }
        store.updateURLOverride(on: safari, pattern: "google.com") {
            $0.isDisabled = true
            $0.transcriptionEngine = TranscriptionEngineKind.whisper.rawValue
            $0.hasLanguageOverride = true
            $0.languageISOCode = "nl"
        }
        store.updateURLOverride(on: safari, pattern: "mail.google.com") {
            $0.cleanupIntensity = CleanupIntensity.aggressive.rawValue
        }

        let url = "https://mail.google.com/inbox"
        #expect(store.cleanupIntensity(forBundleID: "com.apple.Safari", url: url, fallback: .standard) == .aggressive)
        #expect(store.language(forBundleID: "com.apple.Safari", url: url, fallback: .auto).isoCode == "nl")
        #expect(store.hasLanguageOverride(forBundleID: "com.apple.Safari", url: url))
        #expect(store.transcriptionEngine(forBundleID: "com.apple.Safari", url: url, fallback: .parakeet) == .whisper)
        #expect(store.isDisabled(bundleID: "com.apple.Safari", url: url))
    }

    @Test func subdomainExplicitAutoLanguageWinsOverParentDomainRule() throws {
        let container = try makeContainer()
        let store = AppOverrideStore(context: container.mainContext)
        let safari = makeAppOverride(store, in: container, bundleID: "com.apple.Safari")

        store.updateURLOverride(on: safari, pattern: "google.com") {
            $0.hasLanguageOverride = true
            $0.languageISOCode = "nl"
        }
        store.updateURLOverride(on: safari, pattern: "mail.google.com") {
            $0.hasLanguageOverride = true
            $0.languageISOCode = nil
        }

        let german = DictationLanguage(isoCode: "de")
        #expect(store.language(forBundleID: "com.apple.Safari", url: "https://mail.google.com", fallback: german) == .auto)
        #expect(store.hasLanguageOverride(forBundleID: "com.apple.Safari", url: "https://mail.google.com"))
    }

    @Test func clearingSiteDisableRestoresAppLevelDisableInheritance() throws {
        let container = try makeContainer()
        let store = AppOverrideStore(context: container.mainContext)
        let safari = makeAppOverride(store, in: container, bundleID: "com.apple.Safari")

        store.update(bundleID: "com.apple.Safari") { $0.isDisabled = true }
        store.updateURLOverride(on: safari, pattern: "mail.google.com") { $0.isDisabled = true }
        // Turning the site toggle OFF writes `nil` (inherit), not `false`.
        store.updateURLOverride(on: safari, pattern: "mail.google.com") { $0.isDisabled = nil }

        #expect(store.isDisabled(bundleID: "com.apple.Safari", url: "https://mail.google.com/inbox"))
    }

    // MARK: - Experimental engine filtering for override pickers

    @Test func overridePickerHidesExperimentalEnginesUnlessAssigned() throws {
        let suite = "EchoNodeTests.SiteRules.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = SettingsStore(defaults: defaults)
        #expect(!store.showExperimentalEngines)
        #expect(!store.selectableEngines(including: nil).contains(.nemotronStreaming))
        #expect(!store.selectableEngines(including: .whisper).contains(.nemotronStreaming))
        #expect(store.selectableEngines(including: .nemotronStreaming).contains(.nemotronStreaming))
    }
}
