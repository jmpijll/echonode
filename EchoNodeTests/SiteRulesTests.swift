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

    private func makeAppOverride(_ store: AppOverrideStore, in container: ModelContainer, bundleID: String) throws -> AppOverride {
        store.update(bundleID: bundleID) { _ in }
        return try #require(
            container.mainContext.fetch(FetchDescriptor<AppOverride>()).first { $0.bundleID == bundleID }
        )
    }

    // MARK: - Host normalization

    @Test(arguments: [
        ("https://mail.google.com/inbox", "mail.google.com"),
        ("http://mail.google.com/", "mail.google.com"),
        ("mail.google.com/inbox", "mail.google.com"),
        ("mail.google.com.", "mail.google.com"),
        ("  HTTPS://MAIL.GOOGLE.COM:8443/inbox?tab=1#top  ", "mail.google.com"),
        ("Gmail.com", "gmail.com"),
        ("example.com/path?next=https://other.example", "example.com")
    ])
    func normalizedHostPatternExtractsLowercasedHost(raw: String, expected: String) {
        let normalized = AppOverrideStore.normalizedHostPattern(raw)
        #expect(normalized == expected)
        // Normalizing an already-normalized host is strictly idempotent.
        #expect(AppOverrideStore.normalizedHostPattern(expected) == expected)
    }

    @Test(arguments: [
        "",
        "   ",
        "https://",
        "/just/a/path",
        "...",
        "not a host",
        "https://a%40example.com",
        "https://example.com%2Fevil.com",
        "https://example.com%3Fquery",
        "https://example.com%23frag",
        "https://example.com%20space",
        "https://example.com%0Anewline"
    ])
    func normalizedHostPatternRejectsInvalidInputs(raw: String) {
        #expect(AppOverrideStore.normalizedHostPattern(raw) == nil)
    }

    @Test func malformedEncodedHostURLDoesNotMatchSiteRule() throws {
        let container = try makeContainer()
        let store = AppOverrideStore(context: container.mainContext)
        let safari = try makeAppOverride(store, in: container, bundleID: "com.apple.Safari")

        store.updateURLOverride(on: safari, pattern: "example.com") { $0.isDisabled = true }

        #expect(!store.isDisabled(bundleID: "com.apple.Safari", url: "https://a%40example.com"))
    }

    @Test func updateURLOverrideNormalizesAndDeduplicatesPastedURLs() throws {
        let container = try makeContainer()
        let store = AppOverrideStore(context: container.mainContext)
        let safari = try makeAppOverride(store, in: container, bundleID: "com.apple.Safari")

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

    // MARK: - Legacy duplicate identity editing & deterministic tie-breaking

    @Test func identityUpdateAndResolutionHandleLegacyDuplicatePatternsDeterministically() throws {
        let container = try makeContainer()
        let store = AppOverrideStore(context: container.mainContext)
        let safari = try makeAppOverride(store, in: container, bundleID: "com.apple.Safari")

        // Insert the non-canonical legacy pattern FIRST to verify tie-breaking
        // does not depend on insertion order.
        let legacyRule = URLOverride(urlPattern: "example.com.")
        legacyRule.cleanupIntensity = CleanupIntensity.light.rawValue
        legacyRule.hasLanguageOverride = true
        legacyRule.languageISOCode = "nl"

        let canonicalRule = URLOverride(urlPattern: "example.com")
        canonicalRule.cleanupIntensity = CleanupIntensity.aggressive.rawValue

        container.mainContext.insert(legacyRule)
        container.mainContext.insert(canonicalRule)
        safari.urlOverrides.append(legacyRule)
        safari.urlOverrides.append(canonicalRule)
        try container.mainContext.save()

        // Identity-based mutation updates only the exact row passed in.
        store.updateURLOverride(legacyRule) { $0.isDisabled = true }
        #expect(legacyRule.isDisabled == true)
        #expect(canonicalRule.isDisabled == nil)

        // Resolution prefers canonical `example.com` over legacy `example.com.`
        // for properties both define, while inheriting unset properties across them.
        let url = "https://example.com/page"
        #expect(store.cleanupIntensity(forBundleID: "com.apple.Safari", url: url, fallback: .standard) == .aggressive)
        #expect(store.language(forBundleID: "com.apple.Safari", url: url, fallback: .auto).isoCode == "nl")
        #expect(store.isDisabled(bundleID: "com.apple.Safari", url: url))
    }

    // MARK: - Multi-rule per-property inheritance

    @Test func subdomainRuleInheritsUnsetPropertiesFromParentDomainRule() throws {
        let container = try makeContainer()
        let store = AppOverrideStore(context: container.mainContext)
        let safari = try makeAppOverride(store, in: container, bundleID: "com.apple.Safari")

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
        let safari = try makeAppOverride(store, in: container, bundleID: "com.apple.Safari")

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

    @Test func triStateSiteDictationSupportsInheritEnabledAndDisabled() throws {
        let container = try makeContainer()
        let store = AppOverrideStore(context: container.mainContext)
        let safari = try makeAppOverride(store, in: container, bundleID: "com.apple.Safari")

        store.update(bundleID: "com.apple.Safari") { $0.isDisabled = true }
        store.updateURLOverride(on: safari, pattern: "mail.google.com") { $0.isDisabled = nil }
        let rule = try #require(safari.urlOverrides.first)

        // Inherit (`nil`) falls back to the app-level disable.
        #expect(store.isDisabled(bundleID: "com.apple.Safari", url: "https://mail.google.com/inbox"))

        // Explicit Enabled (`false`) overrides the app-level disable.
        store.updateURLOverride(rule) { $0.isDisabled = false }
        #expect(!store.isDisabled(bundleID: "com.apple.Safari", url: "https://mail.google.com/inbox"))

        // Explicit Disabled (`true`) disables even when the app override is enabled.
        store.update(bundleID: "com.apple.Safari") { $0.isDisabled = false }
        store.updateURLOverride(rule) { $0.isDisabled = true }
        #expect(store.isDisabled(bundleID: "com.apple.Safari", url: "https://mail.google.com/inbox"))
    }

    // MARK: - Experimental engine filtering for override pickers

    @Test func overridePickerHidesExperimentalEnginesEvenWhenGloballySelectedUnlessRowOwnsIt() throws {
        let suite = "EchoNodeTests.SiteRules.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = SettingsStore(defaults: defaults)
        store.transcriptionEngine = .nemotronStreaming
        store.showExperimentalEngines = false

        // Global picker keeps the active global engine visible, but unrelated
        // app/site override rows must not inherit that exception.
        #expect(store.selectableEngines.contains(.nemotronStreaming))
        #expect(!store.overrideSelectableEngines(including: nil).contains(.nemotronStreaming))
        #expect(!store.overrideSelectableEngines(including: .whisper).contains(.nemotronStreaming))
        #expect(store.overrideSelectableEngines(including: .nemotronStreaming).contains(.nemotronStreaming))

        // When experimental engines are revealed, all are offered without duplicates.
        store.showExperimentalEngines = true
        let revealed = store.overrideSelectableEngines(including: .nemotronStreaming)
        #expect(revealed.filter { $0 == .nemotronStreaming }.count == 1)
    }
}
