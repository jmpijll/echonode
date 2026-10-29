@testable import EchoNode
import Foundation
import SwiftData
import Testing

/// M54: only the no-op short-circuits are safely unit-testable — a real
/// translate call needs the live Translation framework (a downloaded
/// language pack, an on-device model), the same "no unit tests for real
/// system state" precedent every other framework-backed engine in this
/// codebase already follows (`VoiceLockModel`, `VocabularyBoostingModel`,
/// the ASR engines themselves). What's tested here matters precisely
/// because it's the difference between "did nothing" and "made a real,
/// possibly slow, possibly failing framework call" for the overwhelmingly
/// common case (dictating in the language you already translate into).
@MainActor
struct DictationTranslatorTests {
    @Test func sameSourceAndTargetIsANoOp() async {
        let translator = DictationTranslator()
        let result = await translator.translate("hello world", from: "en", to: "en")
        #expect(result == "hello world")
    }

    @Test func emptyTextIsANoOpEvenForADifferentPair() async {
        let translator = DictationTranslator()
        let result = await translator.translate("", from: "nl", to: "en")
        #expect(result == "")
    }
}

@MainActor
private final class FakeTranslator: DictationTranslating {
    var result: String?
    private(set) var targets: [String] = []

    init(result: String?) {
        self.result = result
    }

    func translate(_ text: String, from sourceCode: String, to targetCode: String) async -> String? {
        targets.append(targetCode)
        return result
    }
}

@MainActor
struct DictationEnhancerTranslationTests {
    private let dutch = DictationLanguage(isoCode: "nl")
    private let english = DictationLanguage(isoCode: "en")

    @Test func successfulTranslationLabelsTheTextWithTheTargetLanguage() async {
        let translator = FakeTranslator(result: "good morning")

        let step = await DictationEnhancer.translatedForPolish(
            "goedemorgen", language: dutch, from: "nl", to: english, using: translator
        )

        #expect(step.text == "good morning")
        #expect(step.language == english)
        #expect(translator.targets == ["en"])
    }

    @Test func failedTranslationKeepsTheSourceTextAndItsOwnLanguage() async {
        let translator = FakeTranslator(result: nil)

        let step = await DictationEnhancer.translatedForPolish(
            "goedemorgen", language: dutch, from: "nl", to: english, using: translator
        )

        #expect(step.text == "goedemorgen")
        #expect(step.language == dutch)
    }

    @Test func failedTranslationOfAutoDetectedSpeechLeavesTheHintToTheDetectedLanguage() async {
        let step = await DictationEnhancer.translatedForPolish(
            "goedemorgen", language: .auto, from: "nl", to: english, using: FakeTranslator(result: nil)
        )
        let hint = PolishPromptBuilder.languageHint(selected: step.language, detectedCode: "nl")

        #expect(hint?.text == dutch.englishName)
        #expect(hint?.isCertain == false)
    }

    @Test func successfulTranslationGivesACertainTargetLanguageHint() async {
        let step = await DictationEnhancer.translatedForPolish(
            "goedemorgen", language: dutch, from: "nl", to: english, using: FakeTranslator(result: "good morning")
        )
        let hint = PolishPromptBuilder.languageHint(selected: step.language, detectedCode: "nl")

        #expect(hint?.text == english.englishName)
        #expect(hint?.isCertain == true)
    }
}

private actor RecordingPolisher: DictationPolishing {
    nonisolated var isAvailable: Bool {
        true
    }

    private(set) var texts: [String] = []
    private(set) var hints: [PolishPromptBuilder.LanguageHint?] = []
    private let response: String?

    init(response: String? = nil) {
        self.response = response
    }

    func polish(_ text: String, context _: String?, configuration: PolishPromptBuilder.Configuration) async -> String {
        texts.append(text)
        hints.append(configuration.languageHint)
        return response ?? text
    }
}

/// Suspends inside `translate` until the test lets it finish, so the test
/// can change settings while the enhancer is mid-await.
@MainActor
private final class GatedTranslator: DictationTranslating {
    var result: String?
    private(set) var isSuspended = false
    private var continuation: CheckedContinuation<Void, Never>?

    init(result: String?) {
        self.result = result
    }

    func translate(_: String, from _: String, to _: String) async -> String? {
        isSuspended = true
        await withCheckedContinuation { continuation = $0 }
        return result
    }

    func release() {
        continuation?.resume()
        continuation = nil
    }
}

@MainActor
struct DictationEnhancerSettingsSnapshotTests {
    private struct Rig {
        let enhancer: DictationEnhancer
        let settings: SettingsStore
        let polisher: RecordingPolisher
        let container: ModelContainer
    }

    private func makeRig(translator: any DictationTranslating, polishResponse: String? = nil) throws -> Rig {
        let container = try ModelContainer(
            for: DictionaryEntry.self, VoiceSnippet.self, AppCategoryAssignment.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let suiteName = "test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        let settings = SettingsStore(defaults: defaults)
        settings.crossLanguageTranslationEnabled = true
        settings.crossLanguageTargetLanguage = DictationLanguage(isoCode: "en")
        let polisher = RecordingPolisher(response: polishResponse)
        let context = container.mainContext
        let enhancer = DictationEnhancer(
            dictionary: DictionaryStore(context: context),
            snippets: SnippetStore(context: context),
            appCategories: AppCategoryStore(context: context),
            settings: settings,
            polisher: polisher,
            translator: translator
        )
        return Rig(enhancer: enhancer, settings: settings, polisher: polisher, container: container)
    }

    private func dutchDictation(_ rig: Rig) async -> CaptureOutcome {
        let resolution = DictationResolution(
            language: DictationLanguage(isoCode: "nl"), intensity: .standard, fieldContext: nil, bundleID: nil
        )
        return await rig.enhancer.enhanceAndPolish(
            Transcript(text: "goedemorgen", detectedLanguageCode: nil, tokenTimings: nil),
            resolution: resolution, duration: 1, engine: .parakeet
        )
    }

    @Test func explicitlyTranslatedTextIsTheSafetyFallbackInput() async throws {
        let rig = try makeRig(
            translator: FakeTranslator(result: "Good morning."),
            polishResponse: "Good morning. Here is your answer."
        )
        let outcome = await dutchDictation(rig)
        guard case let .transcribed(captured) = outcome else {
            Issue.record("Expected a transcribed outcome")
            return
        }
        #expect(captured.transcript == "Good morning.")
        withExtendedLifetime(rig.container) {}
    }

    @Test func targetChangedMidTranslationDoesNotRelabelTheResult() async throws {
        let translator = GatedTranslator(result: "good morning")
        let rig = try makeRig(translator: translator)
        defer { withExtendedLifetime(rig.container) {} }

        let run = Task { await dutchDictation(rig) }
        while !translator.isSuspended {
            await Task.yield()
        }
        rig.settings.crossLanguageTargetLanguage = DictationLanguage(isoCode: "de")
        translator.release()
        _ = await run.value

        let texts = await rig.polisher.texts
        #expect(texts.count == 1)
        #expect(texts.first?.lowercased().hasPrefix("good morning") == true)
        let hint = try #require(await rig.polisher.hints.first ?? nil)
        #expect(hint.text == DictationLanguage(isoCode: "en").englishName)
        #expect(hint.isCertain)
    }

    @Test func failedTranslationPassesTheSourceTextAndSourceLanguageHintToPolish() async throws {
        let translator = GatedTranslator(result: nil)
        let rig = try makeRig(translator: translator)
        defer { withExtendedLifetime(rig.container) {} }

        let run = Task { await dutchDictation(rig) }
        while !translator.isSuspended {
            await Task.yield()
        }
        translator.release()
        _ = await run.value

        // The rule pipeline may recapitalize or punctuate; what matters is that it is still the Dutch source.
        let texts = await rig.polisher.texts
        #expect(texts.count == 1)
        #expect(texts.first?.lowercased().hasPrefix("goedemorgen") == true)
        let hint = try #require(await rig.polisher.hints.first ?? nil)
        #expect(hint.text == DictationLanguage(isoCode: "nl").englishName)
    }
}
