@testable import EchoNode
import SwiftData
import Testing

@MainActor
struct AppOverrideStoreTests {
    private func makeContainer() throws -> ModelContainer {
        try ModelContainer(
            for: AppOverride.self, URLOverride.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
    }

    private func allOverrides(in container: ModelContainer) -> [AppOverride] {
        (try? container.mainContext.fetch(FetchDescriptor<AppOverride>())) ?? []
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

    /// A real bug found in the M57 review: `transcriptionEngine`'s app-level
    /// branch used `TranscriptionEngineKind(rawValue:)` instead of
    /// `(persisted:)`, unlike the site-rule branch a few lines below it
    /// (fixed by M47's own migration commit) — so a per-app override set to
    /// a since-retired engine (the pre-M47 "appleSpeechStreaming") silently
    /// fell back to the global default at dictation time, even though
    /// Settings' own picker binding kept showing the override correctly.
    @Test func transcriptionEngineOverrideMigratesARetiredRawValue() throws {
        let container = try makeContainer()
        let store = AppOverrideStore(context: container.mainContext)

        store.update(bundleID: "com.apple.mail") { $0.transcriptionEngine = "appleSpeechStreaming" }

        #expect(store.transcriptionEngine(forBundleID: "com.apple.mail", fallback: .parakeet) == .appleSpeech)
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
        let created = try #require(allOverrides(in: container).first { $0.bundleID == "com.example.game" })

        store.delete(created)

        #expect(!store.isDisabled(bundleID: "com.example.game"))
        #expect(allOverrides(in: container).isEmpty)
    }

    @Test func blankBundleIDIsIgnored() throws {
        let container = try makeContainer()
        let store = AppOverrideStore(context: container.mainContext)

        store.update(bundleID: "   ") { $0.isDisabled = true }

        #expect(allOverrides(in: container).isEmpty)
    }

    // MARK: - Site rules (M19)

    private func makeAppOverride(_ store: AppOverrideStore, in container: ModelContainer, bundleID: String) -> AppOverride {
        store.update(bundleID: bundleID) { _ in }
        return allOverrides(in: container).first { $0.bundleID == bundleID }!
    }

    @Test func siteRuleWinsOverTheAppsOwnOverride() throws {
        let container = try makeContainer()
        let store = AppOverrideStore(context: container.mainContext)
        let safari = makeAppOverride(store, in: container, bundleID: "com.apple.Safari")
        store.update(bundleID: "com.apple.Safari") { $0.cleanupIntensity = CleanupIntensity.light.rawValue }
        store.updateURLOverride(on: safari, pattern: "gmail.com") { $0.cleanupIntensity = CleanupIntensity.aggressive.rawValue }

        let result = store.cleanupIntensity(forBundleID: "com.apple.Safari", url: "https://gmail.com/mail", fallback: .standard)

        #expect(result == .aggressive)
    }

    @Test func nonMatchingURLFallsBackToTheAppsOwnOverride() throws {
        let container = try makeContainer()
        let store = AppOverrideStore(context: container.mainContext)
        let safari = makeAppOverride(store, in: container, bundleID: "com.apple.Safari")
        store.update(bundleID: "com.apple.Safari") { $0.cleanupIntensity = CleanupIntensity.light.rawValue }
        store.updateURLOverride(on: safari, pattern: "gmail.com") { $0.cleanupIntensity = CleanupIntensity.aggressive.rawValue }

        let result = store.cleanupIntensity(forBundleID: "com.apple.Safari", url: "https://github.com", fallback: .standard)

        #expect(result == .light, "github.com doesn't match the gmail.com rule, so the app-level override should apply")
    }

    @Test func subdomainMatchesAParentDomainPattern() throws {
        let container = try makeContainer()
        let store = AppOverrideStore(context: container.mainContext)
        let safari = makeAppOverride(store, in: container, bundleID: "com.apple.Safari")
        store.updateURLOverride(on: safari, pattern: "google.com") { $0.isDisabled = true }

        #expect(store.isDisabled(bundleID: "com.apple.Safari", url: "https://mail.google.com/inbox"))
    }

    @Test func parentDomainDoesNotMatchAMoreSpecificSubdomainPattern() throws {
        let container = try makeContainer()
        let store = AppOverrideStore(context: container.mainContext)
        let safari = makeAppOverride(store, in: container, bundleID: "com.apple.Safari")
        store.updateURLOverride(on: safari, pattern: "mail.google.com") { $0.isDisabled = true }

        #expect(!store.isDisabled(bundleID: "com.apple.Safari", url: "https://google.com/search"))
    }

    @Test func theMoreSpecificOfTwoMatchingPatternsWins() throws {
        let container = try makeContainer()
        let store = AppOverrideStore(context: container.mainContext)
        let safari = makeAppOverride(store, in: container, bundleID: "com.apple.Safari")
        store.updateURLOverride(on: safari, pattern: "google.com") { $0.cleanupIntensity = CleanupIntensity.light.rawValue }
        store.updateURLOverride(on: safari, pattern: "mail.google.com") { $0.cleanupIntensity = CleanupIntensity.aggressive.rawValue }

        let result = store.cleanupIntensity(forBundleID: "com.apple.Safari", url: "https://mail.google.com/inbox", fallback: .standard)

        #expect(result == .aggressive)
    }

    @Test func siteRuleFieldLeftUnsetInheritsFromTheAppOverrideNotTheGlobalFallback() throws {
        let container = try makeContainer()
        let store = AppOverrideStore(context: container.mainContext)
        let safari = makeAppOverride(store, in: container, bundleID: "com.apple.Safari")
        store.update(bundleID: "com.apple.Safari") { $0.transcriptionEngine = TranscriptionEngineKind.whisper.rawValue }
        // This rule only touches isDisabled — transcriptionEngine is left nil.
        store.updateURLOverride(on: safari, pattern: "gmail.com") { $0.isDisabled = true }

        let result = store.transcriptionEngine(forBundleID: "com.apple.Safari", url: "https://gmail.com", fallback: .parakeet)

        #expect(result == .whisper, "an unset field on a matching rule should inherit the app override, not the global fallback")
    }

    @Test func malformedURLGracefullyFallsBackToTheAppOverride() throws {
        let container = try makeContainer()
        let store = AppOverrideStore(context: container.mainContext)
        let safari = makeAppOverride(store, in: container, bundleID: "com.apple.Safari")
        store.update(bundleID: "com.apple.Safari") { $0.isDisabled = true }
        store.updateURLOverride(on: safari, pattern: "gmail.com") { $0.isDisabled = false }

        #expect(store.isDisabled(bundleID: "com.apple.Safari", url: "not a url"))
    }

    @Test func updatingASiteRuleIsCaseInsensitiveAndReusesTheSameRow() throws {
        let container = try makeContainer()
        let store = AppOverrideStore(context: container.mainContext)
        let safari = makeAppOverride(store, in: container, bundleID: "com.apple.Safari")

        store.updateURLOverride(on: safari, pattern: "Gmail.com") { $0.isDisabled = true }
        store.updateURLOverride(on: safari, pattern: "gmail.com") { $0.cleanupIntensity = CleanupIntensity.aggressive.rawValue }

        #expect(safari.urlOverrides.count == 1)
        #expect(safari.urlOverrides.first?.isDisabled == true)
        #expect(safari.urlOverrides.first?.cleanupIntensity == CleanupIntensity.aggressive.rawValue)
    }

    @Test func deletingASiteRuleRemovesItButNotTheAppOverride() throws {
        let container = try makeContainer()
        let store = AppOverrideStore(context: container.mainContext)
        let safari = makeAppOverride(store, in: container, bundleID: "com.apple.Safari")
        store.updateURLOverride(on: safari, pattern: "gmail.com") { $0.isDisabled = true }
        let rule = safari.urlOverrides[0]

        store.deleteURLOverride(rule, from: safari)

        #expect(safari.urlOverrides.isEmpty)
        #expect(allOverrides(in: container).contains { $0.bundleID == "com.apple.Safari" })
    }

    // MARK: - resolutionURL (M25 review fix)

    /// The URL read costs a synchronous Apple Event into the browser — it
    /// must be skipped entirely (nil, no AppleScript) unless the app's
    /// override actually has site rules to match against. The
    /// rules-do-exist branch can't be exercised here (it would send a real
    /// Apple Event); a non-browser bundle ID keeps it safe below.
    @Test func resolutionURLIsNilWithoutAnyOverride() throws {
        let container = try makeContainer()
        let store = AppOverrideStore(context: container.mainContext)

        #expect(store.resolutionURL(forBundleID: "com.apple.Safari") == nil)
        #expect(store.resolutionURL(forBundleID: nil) == nil)
    }

    @Test func resolutionURLIsNilWhenTheOverrideHasNoSiteRules() throws {
        let container = try makeContainer()
        let store = AppOverrideStore(context: container.mainContext)
        store.update(bundleID: "com.apple.Safari") { $0.isDisabled = true }

        #expect(store.resolutionURL(forBundleID: "com.apple.Safari") == nil)
    }

    @Test func resolutionURLWithRulesOnANonBrowserFallsThroughToNil() throws {
        let container = try makeContainer()
        let store = AppOverrideStore(context: container.mainContext)
        let fake = makeAppOverride(store, in: container, bundleID: "com.example.notabrowser")
        store.updateURLOverride(on: fake, pattern: "example.com") { $0.isDisabled = true }

        // Rules exist, so the gate opens — but BrowserURLReader doesn't
        // recognize the bundle ID, so no Apple Event is sent and the
        // result is still nil.
        #expect(store.resolutionURL(forBundleID: "com.example.notabrowser") == nil)
    }
}
