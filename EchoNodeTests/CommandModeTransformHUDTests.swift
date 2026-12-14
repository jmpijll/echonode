import AppKit
import ApplicationServices
@testable import EchoNode
import Foundation
import SwiftData
import Testing

private actor TransformStubEngine: TranscriptionEngine {
    var isReady: Bool {
        true
    }

    var modelDirectory: URL? {
        nil
    }

    func prepare(progress: @escaping @Sendable (Double) -> Void) async throws {
        progress(1)
    }

    func transcribe(
        _ samples: [Float], language: DictationLanguage, terms: [VocabularyBoostTerm], includeWordConfidence: Bool
    ) async throws -> Transcript {
        Transcript(text: "")
    }

    func removeDownload(knownDirectory _: URL?) async throws {}
}

private struct StubVAD: VoiceActivityDetecting {
    func speechRanges(in samples: [Float], whisperMode: Bool) async throws -> [Range<Int>] {
        []
    }
}

private actor StubCommandModel: CommandModelRunning {
    let available: Bool
    let result: CommandModelResult

    init(available: Bool = true, result: CommandModelResult = .succeeded("Rewritten text")) {
        self.available = available
        self.result = result
    }

    nonisolated var isAvailable: Bool {
        available
    }

    func run(instruction: String, selectedText: String?) async -> CommandModelResult {
        result
    }
}

private actor NoOpPrewarming: DictationModelPrewarming {
    nonisolated var isAvailable: Bool {
        false
    }

    func prewarm(recordingID: UUID) async {}
    func discardPrewarm(recordingID: UUID) async {}
}

@MainActor
struct CommandModeTransformHUDTests {
    private static let screenFrame = NSRect(x: 0, y: 0, width: 1440, height: 900)

    private struct Harness {
        let appState: AppState
        let hud: HUDPanelController
        let undoOffer: CleanupUndoOffer
        let platform: FakeInsertionPlatform
        let coordinator: CommandModeCoordinator
        let container: ModelContainer
        private let suiteName: String
        private let defaults: UserDefaults
        private let tempDirectory: URL

        init(selectedText: String = "hello world", modelResult: CommandModelResult = .succeeded("Rewritten text")) throws {
            suiteName = "CommandModeTransformHUDTests.\(UUID().uuidString)"
            defaults = try #require(UserDefaults(suiteName: suiteName))
            defaults.removePersistentDomain(forName: suiteName)
            let settings = SettingsStore(defaults: defaults)
            appState = AppState()
            tempDirectory = FileManager.default.temporaryDirectory
                .appending(path: "CommandModeTransformHUDTests-\(UUID().uuidString)", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
            let audio = AudioCaptureService(
                settings: settings,
                devices: AudioInputDeviceMonitor(listing: { [] }, defaultListing: { nil }),
                recovery: RecordingRecovery(baseDirectory: tempDirectory)
            )
            let hud = HUDPanelController(
                appState: appState, audio: audio, settings: settings, visibleFrame: { CommandModeTransformHUDTests.screenFrame }
            )
            self.hud = hud
            container = try ModelContainer(
                for: DictationHistoryEntry.self, DictionaryEntry.self, AppOverride.self, TransformPreset.self,
                configurations: ModelConfiguration(isStoredInMemoryOnly: true)
            )
            let history = HistoryStore(context: container.mainContext)
            let platform = FakeInsertionPlatform(frontmostBundleID: "com.example.editor")
            platform.selectedTextValue = selectedText
            platform.field = FieldSnapshot(text: selectedText, selection: NSRange(location: 0, length: selectedText.utf16.count))
            let element = AXUIElementCreateSystemWide()
            platform.focusedElementValue = element
            self.platform = platform

            let undoOffer = CleanupUndoOffer(
                appState: appState,
                undoer: CleanupUndoer(
                    platform: platform, ownBundleID: "com.jmpijll.EchoNode", ownProcessID: FakeInsertionPlatform.echoNodeProcessID
                ),
                history: history, shortcut: FakeUndoShortcut(), clock: ManualClock(),
                present: { hud.showUndoOffer() }, dismissPill: { hud.hide() }, flash: { hud.flash($0) }
            )
            hud.onTakeover = { [weak undoOffer] in undoOffer?.withdraw() }
            self.undoOffer = undoOffer

            let insertion = InsertionService(
                platform: platform, ownBundleID: "com.jmpijll.EchoNode",
                scratchpadIsKey: { false }, ownWindowIsKey: { false }
            )
            let modelManager = ModelManager(
                settings: settings, parakeet: TransformStubEngine(), parakeetUltra: TransformStubEngine(),
                whisper: TransformStubEngine(), nemotronStreaming: TransformStubEngine(), appleSpeech: TransformStubEngine()
            )
            coordinator = CommandModeCoordinator(
                appState: appState, settings: settings, permissions: PermissionsService(readStatus: { (.granted, .granted) }),
                audio: audio, hud: hud, vad: StubVAD(), modelManager: modelManager, insertion: insertion,
                history: history, dictionary: DictionaryStore(context: container.mainContext),
                appOverrides: AppOverrideStore(context: container.mainContext),
                commandSession: StubCommandModel(result: modelResult), soundFeedback: SoundFeedback(settings: settings),
                systemAudioMuter: SystemAudioMuter(settings: settings),
                transformRunner: TransformRunner(insertion: insertion, history: history),
                prewarmer: DictationPrewarmer(appState: appState, polisher: NoOpPrewarming(), allowsPrewarming: { false }),
                selectionReader: SelectionReader(platform: platform),
                focusedElement: { element }, frontmostBundleID: { "com.example.editor" }
            )
        }

        func cleanup() {
            hud.hide()
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDirectory)
            withExtendedLifetime(container) {}
        }
    }

    private func makeHarness(
        selectedText: String = "hello world",
        modelResult: CommandModelResult = .succeeded("Rewritten text")
    ) throws -> Harness {
        try Harness(selectedText: selectedText, modelResult: modelResult)
    }

    private func showActiveUndoOffer(in harness: Harness) {
        harness.undoOffer.offer(PendingCleanupUndo(rawText: "raw text", anchor: nil, entry: nil))
        #expect(harness.undoOffer.isOffering)
        #expect(harness.hud.isPanelVisible)
    }

    @Test func runTransformHidesHUDWhenAnUndoOfferWasVisibleAndNoFlashFollows() async throws {
        let harness = try makeHarness()
        defer { harness.cleanup() }
        showActiveUndoOffer(in: harness)

        let preset = TransformPreset(name: "Polish", instruction: "Improve clarity", sortOrder: 0)
        await harness.coordinator.runTransform(preset)

        #expect(harness.appState.phase == .idle)
        #expect(harness.appState.hudFlash == nil)
        #expect(!harness.undoOffer.isOffering)
        #expect(!harness.hud.isPanelVisible)
    }

    @Test func runCasingHidesHUDWhenAnUndoOfferWasVisibleAndNoFlashFollows() async throws {
        let harness = try makeHarness(selectedText: "hello world")
        defer { harness.cleanup() }
        showActiveUndoOffer(in: harness)

        await harness.coordinator.runCasing(.camelCase)

        #expect(harness.appState.phase == .idle)
        #expect(harness.appState.hudFlash == nil)
        #expect(!harness.undoOffer.isOffering)
        #expect(!harness.hud.isPanelVisible)
        #expect(harness.platform.accessibilityWrites.last == "helloWorld")
    }

    @Test func runTransformFlashesCopiedNoticeWhenWriteIsUncertain() async throws {
        let harness = try makeHarness()
        defer { harness.cleanup() }
        harness.platform.accessibilityWriteIsUncertain = true
        harness.platform.uncertainWriteApplies = false
        showActiveUndoOffer(in: harness)

        let preset = TransformPreset(name: "Polish", instruction: "Improve clarity", sortOrder: 0)
        await harness.coordinator.runTransform(preset)

        #expect(harness.appState.phase == .idle)
        #expect(harness.appState.hudFlash == .copiedToClipboard)
        #expect(!harness.undoOffer.isOffering)
        #expect(harness.hud.isPanelVisible)
    }

    @Test func runTransformHidesHUDWhenTheModelProducesNothing() async throws {
        let harness = try makeHarness(modelResult: .emptyOutput)
        defer { harness.cleanup() }
        showActiveUndoOffer(in: harness)

        let preset = TransformPreset(name: "Polish", instruction: "Improve clarity", sortOrder: 0)
        await harness.coordinator.runTransform(preset)

        #expect(harness.appState.phase == .idle)
        if case .emptyOutput = harness.coordinator.lastOutcome {} else {
            Issue.record("Expected an empty-output outcome")
        }
        #expect(!harness.hud.isPanelVisible)
    }

    /// Every failure keeps the selection exactly as it was: nothing is inserted,
    /// nothing is written to History, and the status names what went wrong
    /// instead of blaming Apple Intelligence for all of them.
    @Test(arguments: [
        CommandModelResult.unavailable, .contextTooLong, .cancelled, .emptyOutput, .failed("The model refused.")
    ])
    func aFailedModelResultLeavesTheSelectionUntouched(failed result: CommandModelResult) async throws {
        let harness = try makeHarness(modelResult: result)
        defer { harness.cleanup() }

        let preset = TransformPreset(name: "Polish", instruction: "Improve clarity", sortOrder: 0)
        await harness.coordinator.runTransform(preset)

        #expect(harness.appState.phase == .idle)
        #expect(harness.platform.accessibilityWrites.isEmpty)
        #expect(harness.platform.pasteboardString == nil)
        #expect(harness.platform.field?.text == "hello world")
        #expect(harness.platform.selectedTextValue == "hello world")
        try #expect(harness.container.mainContext.fetch(FetchDescriptor<DictationHistoryEntry>()).isEmpty)
        switch (result, harness.coordinator.lastOutcome) {
        case (.unavailable, .unavailable), (.contextTooLong, .contextTooLong),
             (.cancelled, .cancelled), (.emptyOutput, .emptyOutput):
            break
        case let (.failed(expected), .generationFailed(actual)):
            #expect(actual == expected)
            let description = try #require(harness.coordinator.lastOutcome?.statusDescription)
            #expect(!description.isEmpty)
            #expect(!description.contains(expected))
            #expect(description != CommandOutcome.unavailable.statusDescription)
            #expect(description != CommandOutcome.contextTooLong.statusDescription)
        default:
            Issue.record("Outcome \(String(describing: harness.coordinator.lastOutcome)) does not match \(result)")
        }
    }

    @Test func aSuccessfulTransformStillRewritesTheSelection() async throws {
        let harness = try makeHarness(modelResult: .succeeded("Rewritten text"))
        defer { harness.cleanup() }

        let preset = TransformPreset(name: "Polish", instruction: "Improve clarity", sortOrder: 0)
        await harness.coordinator.runTransform(preset)

        #expect(harness.platform.accessibilityWrites == ["Rewritten text"])
        if case let .transformCompleted(name, text) = harness.coordinator.lastOutcome {
            #expect(name == "Polish")
            #expect(text == "Rewritten text")
        } else {
            Issue.record("Expected a completed transform")
        }
    }
}
