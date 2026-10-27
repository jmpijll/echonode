import ApplicationServices
@testable import EchoNode
import Foundation
import SwiftData
import Testing

/// Answers with the text it was given and remembers what context it got.
private final class ContextRecordingPolisher: DictationPolishing, @unchecked Sendable {
    var available = true
    private(set) var calls: [(text: String, context: String?)] = []

    var isAvailable: Bool {
        available
    }

    func polish(_ text: String, context: String?, configuration _: PolishPromptBuilder.Configuration) async -> String {
        calls.append((text, context))
        return text
    }
}

@MainActor
private final class NeverTranslates: DictationTranslating {
    func translate(_: String, from _: String, to _: String) async -> String? {
        nil
    }
}

/// The field's text is fetched when polish is about to run on the text it will
/// polish, not before the transcription exists.
@MainActor
struct PolishContextTimingTests {
    private struct Rig {
        let enhancer: DictationEnhancer
        let polisher: ContextRecordingPolisher
        let platform: FakeInsertionPlatform
        let reader: FieldContextReader
        let container: ModelContainer
        let field: PinnedField?
    }

    private func makeRig() throws -> Rig {
        let container = try ModelContainer(
            for: DictionaryEntry.self, VoiceSnippet.self, AppCategoryAssignment.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let suiteName = "test.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        let settings = SettingsStore(defaults: defaults)
        let polisher = ContextRecordingPolisher()
        let context = container.mainContext
        let enhancer = DictationEnhancer(
            dictionary: DictionaryStore(context: context), snippets: SnippetStore(context: context),
            appCategories: AppCategoryStore(context: context), settings: settings, polisher: polisher,
            translator: NeverTranslates()
        )
        let platform = FakeInsertionPlatform(frontmostBundleID: "com.app")
        platform.field = FieldSnapshot(text: "Dear Sam, thanks for", selection: NSRange(location: 20, length: 0))
        let reader = FieldContextReader(platform: platform, ownProcessID: FakeInsertionPlatform.echoNodeProcessID)
        let destination = InsertionDestination(
            bundleID: "com.app", url: nil, element: AXUIElementCreateSystemWide(), ownApp: nil
        )
        return Rig(
            enhancer: enhancer, polisher: polisher, platform: platform, reader: reader, container: container,
            field: reader.pin(destination)
        )
    }

    private func dictate(_ text: String, intensity: CleanupIntensity = .standard, in rig: Rig) async {
        let reader = rig.reader
        let field = rig.field
        let resolution = DictationResolution(
            language: DictationLanguage(isoCode: "en"), intensity: intensity,
            fieldContext: { reader.contextForPolish(in: field) }, bundleID: "com.app"
        )
        _ = await rig.enhancer.enhanceAndPolish(
            Transcript(text: text, detectedLanguageCode: nil, tokenTimings: nil), resolution: resolution, duration: 1,
            engine: .parakeet
        )
    }

    @Test func polishOnReadsTheFieldOnceAndPassesItToPolish() async throws {
        let rig = try makeRig()
        defer { withExtendedLifetime(rig.container) {} }

        await dictate("thanks for the report", in: rig)

        #expect(rig.platform.valueReads == 1)
        #expect(rig.polisher.calls.count == 1)
        #expect(rig.polisher.calls.first?.context == "Dear Sam, thanks for")
    }

    @Test func cleanupOffReadsNothing() async throws {
        let rig = try makeRig()
        defer { withExtendedLifetime(rig.container) {} }

        await dictate("thanks for the report", intensity: .off, in: rig)

        #expect(rig.platform.readLog.isEmpty)
    }

    @Test func aModelThatIsGoneReadsNothing() async throws {
        let rig = try makeRig()
        defer { withExtendedLifetime(rig.container) {} }
        rig.polisher.available = false

        await dictate("thanks for the report", in: rig)

        #expect(rig.platform.readLog.isEmpty)
    }

    @Test func anEmptyTranscriptReadsNothing() async throws {
        let rig = try makeRig()
        defer { withExtendedLifetime(rig.container) {} }

        await dictate("", in: rig)

        #expect(rig.platform.readLog.isEmpty)
        #expect(rig.polisher.calls.allSatisfy { $0.context == nil })
    }

    @Test func textThatCleanupReducesToNothingReadsNothing() async throws {
        let rig = try makeRig()
        defer { withExtendedLifetime(rig.container) {} }

        await dictate("um uh", in: rig)

        #expect(rig.platform.readLog.isEmpty)
    }

    @Test func movingToAnotherAppDuringTranscriptionPolishesWithoutContext() async throws {
        let rig = try makeRig()
        defer { withExtendedLifetime(rig.container) {} }
        rig.platform.frontmostBundleID = "com.other"

        await dictate("thanks for the report", in: rig)

        #expect(rig.platform.readLog.isEmpty)
        #expect(rig.polisher.calls.count == 1, "polish still runs")
        #expect(rig.polisher.calls.first?.context == nil)
    }

    @Test func movingToAnotherFieldDuringTranscriptionPolishesWithoutContext() async throws {
        let rig = try makeRig()
        defer { withExtendedLifetime(rig.container) {} }
        rig.platform.focusedElementMatches = false

        await dictate("thanks for the report", in: rig)

        #expect(rig.platform.readLog.isEmpty)
        #expect(rig.polisher.calls.first?.context == nil)
    }

    @Test func aFieldThatTurnedIntoAPasswordFieldIsNotReadAtPolishTime() async throws {
        let rig = try makeRig()
        defer { withExtendedLifetime(rig.container) {} }
        rig.platform.secureAnswer = .secure

        await dictate("thanks for the report", in: rig)

        #expect(rig.platform.readLog == ["verdict"])
        #expect(rig.polisher.calls.first?.context == nil)
    }

    @Test func noPinnedFieldMeansNoReadAndNoClosure() async throws {
        let rig = try makeRig()
        defer { withExtendedLifetime(rig.container) {} }
        let resolution = DictationResolution(
            language: DictationLanguage(isoCode: "en"), intensity: .standard, fieldContext: nil, bundleID: nil
        )

        _ = await rig.enhancer.enhanceAndPolish(
            Transcript(text: "thanks for the report", detectedLanguageCode: nil, tokenTimings: nil),
            resolution: resolution, duration: 1, engine: .parakeet
        )

        #expect(rig.platform.readLog.isEmpty)
        #expect(rig.polisher.calls.first?.context == nil)
    }
}
