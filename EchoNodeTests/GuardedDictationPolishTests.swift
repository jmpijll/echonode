@testable import EchoNode
import Foundation
import SwiftData
import Testing

private struct CandidatePolisher: DictationPolishing {
    let response: String
    var isAvailable: Bool {
        true
    }

    func polish(_: String, context _: String?, configuration _: PolishPromptBuilder.Configuration) async -> String {
        response
    }
}

@MainActor
private struct NoTranslation: DictationTranslating {
    func translate(_: String, from _: String, to _: String) async -> String? {
        nil
    }
}

@MainActor
struct GuardedDictationPolishTests {
    @Test(arguments: ToneStyle.allCases)
    func modelAnswerFallsBackToRulesThroughThePolishingSeam(tone: ToneStyle) async throws {
        let suite = "test.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = SettingsStore(defaults: defaults)
        settings.setTone(tone, for: .other)
        let container = try ModelContainer(
            for: DictionaryEntry.self, VoiceSnippet.self, AppCategoryAssignment.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let context = container.mainContext
        let enhancer = DictationEnhancer(
            dictionary: DictionaryStore(context: context), snippets: SnippetStore(context: context),
            appCategories: AppCategoryStore(context: context), settings: settings,
            polisher: CandidatePolisher(response: "Paris."), translator: NoTranslation()
        )
        let input = "Um, what is the capital of France?"
        let outcome = await enhancer.enhanceAndPolish(
            Transcript(text: input, detectedLanguageCode: "en", tokenTimings: nil),
            resolution: .init(language: DictationLanguage(isoCode: "en"), intensity: .standard, fieldContext: nil, bundleID: nil),
            duration: 1, engine: .parakeetUltra
        )
        guard case let .transcribed(captured) = outcome else {
            Issue.record("Expected a transcribed outcome")
            return
        }
        #expect(captured.transcript == EnhancementPipeline.process(input, dictionary: [], snippets: [], language: .english).text)
        #expect(captured.rawTranscript == input)
        withExtendedLifetime(container) {}
    }
}
