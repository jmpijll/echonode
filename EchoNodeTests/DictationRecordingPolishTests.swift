@testable import EchoNode
import Foundation
import SwiftData
import Testing

@MainActor struct DictationRecordingPolishTests {
    private let text = "The blue bicycle needs new brakes before our long mountain trip next Friday morning. "
        + "The two reports is ready beside the green folder for delivery to our accountant tomorrow. "
        + "My sister packed the red suitcase beside the kitchen door before the taxi arrived."
    private let resolution = DictationResolution(language: .auto, intensity: .light, fieldContext: nil, bundleID: nil)

    @Test func actualEnhancerReusesPreparedRulesAndStillExtractsPressEnterAtTheEnd() async throws {
        let rig = try Rig()
        let cache = try #require(rig.enhancer.makeRecordingPolish(intensity: .light, bundleID: nil))
        rig.enhancer.prepareRecordingPolish(cache, transcript: Transcript(text: text, detectedLanguageCode: "en"), resolution: resolution)
        await cache.waitForPendingWork()
        #expect(await rig.model.inputs.count == 2)
        let raw = text + " press enter"
        let outcome = await rig.enhancer.enhanceAndPolish(
            Transcript(text: raw, detectedLanguageCode: "en"), resolution: resolution, duration: 45,
            engine: .parakeetUltra, recordingPolish: cache
        )
        guard case let .transcribed(capture) = outcome else { Issue.record("Expected a transcript")
            return
        }
        #expect(capture.shouldPressEnter)
        #expect(capture.rawTranscript == raw)
        #expect(capture.transcript == text.replacingOccurrences(of: "reports is", with: "reports are"))
        #expect(capture.engine == .parakeetUltra)
        #expect(await rig.model.inputs.count == 3)
    }

    @Test func translationAndRewritingTonesKeepTheirWholeBlockPath() throws {
        let rig = try Rig()
        rig.settings.crossLanguageTranslationEnabled = true
        #expect(rig.enhancer.makeRecordingPolish(intensity: .light, bundleID: nil) == nil)
        rig.settings.crossLanguageTranslationEnabled = false
        rig.settings.setTone(.casual, for: .other)
        #expect(rig.enhancer.makeRecordingPolish(intensity: .light, bundleID: nil) == nil)
        rig.settings.setTone(.keepMyWords, for: .other)
        #expect(rig.enhancer.makeRecordingPolish(intensity: .off, bundleID: nil) == nil)
    }

    @Test func turningTranslationOnAfterPreparationDoesNotReuseSourceLanguagePolish() async throws {
        let rig = try Rig()
        let cache = try #require(rig.enhancer.makeRecordingPolish(intensity: .light, bundleID: nil))
        rig.enhancer.prepareRecordingPolish(cache, transcript: Transcript(text: text, detectedLanguageCode: "en"), resolution: resolution)
        await cache.waitForPendingWork()
        rig.settings.crossLanguageTranslationEnabled = true
        _ = await rig.enhancer.enhanceAndPolish(
            Transcript(text: text, detectedLanguageCode: "en"), resolution: resolution, duration: 45,
            engine: .parakeetUltra, recordingPolish: cache
        )
        #expect(await rig.model.inputs.last == text)
    }
}

@MainActor private final class Rig {
    let suite = "RecordingPolish.\(UUID().uuidString)"
    let defaults: UserDefaults
    let settings: SettingsStore
    let container: ModelContainer
    let model = RecordingPreparationModel()
    let enhancer: DictationEnhancer

    init() throws {
        defaults = try #require(UserDefaults(suiteName: suite))
        settings = SettingsStore(defaults: defaults)
        container = try ModelContainer(
            for: DictionaryEntry.self, VoiceSnippet.self, AppCategoryAssignment.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let context = container.mainContext
        enhancer = DictationEnhancer(
            dictionary: DictionaryStore(context: context), snippets: SnippetStore(context: context),
            appCategories: AppCategoryStore(context: context), settings: settings, polisher: model, translator: RecordingNoTranslation()
        )
    }

    isolated deinit { defaults.removePersistentDomain(forName: suite) }
}

private actor RecordingPreparationModel: DictationPolishing {
    nonisolated var isAvailable: Bool {
        true
    }

    private(set) var inputs: [String] = []

    func polish(_ text: String, context _: String?, configuration _: PolishPromptBuilder.Configuration) async -> String {
        inputs.append(text)
        return text.replacingOccurrences(of: "reports is", with: "reports are")
    }
}

@MainActor private struct RecordingNoTranslation: DictationTranslating {
    func translate(_: String, from _: String, to _: String) async -> String? {
        nil
    }
}
