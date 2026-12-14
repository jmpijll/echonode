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
    let output: String?

    init(available: Bool = true, output: String? = "Rewritten text") {
        self.available = available
        self.output = output
    }

    nonisolated var isAvailable: Bool {
        available
    }

    func run(instruction: String, selectedText: String?) async -> String? {
        output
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

        init(selectedText: String = "hello world", modelOutput: String? = "Rewritten text") throws {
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
                commandSession: StubCommandModel(output: modelOutput), soundFeedback: SoundFeedback(settings: settings),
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
        modelOutput: String? = "Rewritten text"
    ) throws -> Harness {
        try Harness(selectedText: selectedText, modelOutput: modelOutput)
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

    @Test func runTransformHidesHUDWhenModelReturnsNilAfterEnteringGenerating() async throws {
        let harness = try makeHarness(modelOutput: nil)
        defer { harness.cleanup() }
        showActiveUndoOffer(in: harness)

        let preset = TransformPreset(name: "Polish", instruction: "Improve clarity", sortOrder: 0)
        await harness.coordinator.runTransform(preset)

        #expect(harness.appState.phase == .idle)
        if case .unavailable = harness.coordinator.lastOutcome {} else {
            Issue.record("Expected unavailable outcome")
        }
        #expect(!harness.hud.isPanelVisible)
    }
}
