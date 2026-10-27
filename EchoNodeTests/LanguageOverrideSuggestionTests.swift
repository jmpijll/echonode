@testable import EchoNode
import SwiftData
import Testing

@MainActor struct LanguageOverrideSuggestionTests {
    @Test func explicitAppAndSiteLanguagesAreRecognizedEvenWhenEqualToGlobal() throws {
        let container = try ModelContainer(
            for: AppOverride.self,
            URLOverride.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let store = AppOverrideStore(context: container.mainContext)
        let id = "com.example.browser"
        store.update(bundleID: id) { $0.hasLanguageOverride = true
            $0.languageISOCode = "en"
        }
        #expect(store.hasLanguageOverride(forBundleID: id))
        store.update(bundleID: id) { $0.hasLanguageOverride = false }
        let app = try #require(container.mainContext.fetch(FetchDescriptor<AppOverride>()).first)
        store.updateURLOverride(on: app, pattern: "example.com") { $0.hasLanguageOverride = true
            $0.languageISOCode = "en"
        }
        #expect(store.hasLanguageOverride(forBundleID: id, url: "https://example.com"))
        #expect(!store.hasLanguageOverride(forBundleID: id, url: "https://other.com"))
    }
}
