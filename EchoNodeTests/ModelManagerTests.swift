@testable import EchoNode
import Foundation
import Testing

/// A controllable `TranscriptionEngine` for exercising `ModelManager`'s
/// prepare lifecycle without any real model — the real engines can't run in
/// tests or CI (no models on disk, no network allowed).
private actor FakeEngine: TranscriptionEngine {
    private(set) var prepareCallCount = 0
    private(set) var unloadCallCount = 0
    private(set) var removeCallCount = 0
    /// Every lifecycle call in the order it happened.
    private(set) var events: [String] = []
    private var ready = false
    private let transcribeDelay: Duration
    private let unloadDelay: Duration
    private let prepareDelay: Duration
    private let blockRemoval: Bool
    private var removalWaiter: CheckedContinuation<Void, Never>?

    init(
        transcribeDelay: Duration = .zero,
        unloadDelay: Duration = .zero,
        prepareDelay: Duration = .milliseconds(50),
        blockRemoval: Bool = false
    ) {
        self.transcribeDelay = transcribeDelay
        self.unloadDelay = unloadDelay
        self.prepareDelay = prepareDelay
        self.blockRemoval = blockRemoval
    }

    var isReady: Bool {
        ready
    }

    func prepare(progress: @escaping @Sendable (Double) -> Void) async throws {
        prepareCallCount += 1
        events.append("prepare")
        // Long enough that a second caller reliably arrives while this one
        // is still in flight — what the dedup test below depends on.
        try await Task.sleep(for: prepareDelay)
        ready = true
        progress(1)
    }

    func transcribe(
        _ samples: [Float], language: DictationLanguage, terms: [VocabularyBoostTerm], includeWordConfidence: Bool
    ) async throws -> Transcript {
        events.append("transcribe")
        try await Task.sleep(for: transcribeDelay)
        events.append("transcribed")
        return Transcript(text: "")
    }

    func unload() async {
        events.append("unload")
        try? await Task.sleep(for: unloadDelay)
        unloadCallCount += 1
        ready = false
    }

    var modelDirectory: URL? {
        nil
    }

    func removeDownload(knownDirectory _: URL?) async throws {
        removeCallCount += 1
        if blockRemoval {
            await withCheckedContinuation { removalWaiter = $0 }
        }
        ready = false
    }

    func finishRemoval() {
        removalWaiter?.resume()
        removalWaiter = nil
    }
}

@MainActor
struct ModelManagerTests {
    /// A throwaway UserDefaults suite so tests never touch real preferences.
    private func makeManager(parakeet: FakeEngine) -> ModelManager {
        makeFixture(parakeet: parakeet).manager
    }

    /// `appState.phase` stands in for "the app is busy", exactly as in the
    /// real composition root.
    private struct Fixture {
        let manager: ModelManager
        let settings: SettingsStore
        let appState: AppState
    }

    private func makeFixture(parakeet: FakeEngine = FakeEngine(), whisper: FakeEngine = FakeEngine()) -> Fixture {
        let suiteName = "test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        let settings = SettingsStore(defaults: defaults)
        settings.transcriptionEngine = .parakeet
        let appState = AppState()
        let manager = ModelManager(
            settings: settings,
            parakeet: parakeet,
            parakeetUltra: FakeEngine(),
            whisper: whisper,
            nemotronStreaming: FakeEngine(),
            appleSpeech: FakeEngine(),
            isIdle: { appState.phase == .idle }
        )
        return Fixture(manager: manager, settings: settings, appState: appState)
    }

    private func waitUntil(_ condition: () async -> Bool) async -> Bool {
        for _ in 0 ..< 400 {
            if await condition() {
                return true
            }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return false
    }

    @Test func meetingCannotStartWhileModelRemovalIsInFlight() async {
        let engine = FakeEngine(blockRemoval: true)
        let fixture = makeFixture(parakeet: engine)
        let removal = Task { await fixture.manager.removeDownload(.parakeet) }
        let started = await waitUntil { await engine.removeCallCount == 1 }
        #expect(started)
        #expect(fixture.manager.isInUse(.parakeet))
        #expect(await !(fixture.manager.prepare(.parakeet)))
        #expect(fixture.appState.transition(to: .transcribingFile))
        #expect(!fixture.manager.beginMeetingProcessing())
        await engine.finishRemoval()
        #expect(await removal.value)
        #expect(fixture.appState.transition(to: .idle))
        #expect(!fixture.manager.isInUse(.parakeet))
    }

    @Test func cancellingMeetingPreparationStopsTheModelAndRestoresStatus() async {
        let engine = FakeEngine(prepareDelay: .seconds(5))
        let fixture = makeFixture(parakeet: engine)
        #expect(fixture.appState.transition(to: .transcribingFile))
        #expect(fixture.manager.beginMeetingProcessing())
        let task = Task { try? await fixture.manager.transcribe([], language: .auto, using: .parakeet, forMeeting: true) }
        #expect(await waitUntil { await engine.prepareCallCount == 1 })
        fixture.manager.cancelMeetingPreparation()
        _ = await task.value
        #expect(await !(engine.isReady))
        #expect(fixture.manager.status[.parakeet] == .notDownloaded)
        fixture.manager.endMeetingProcessing()
        #expect(fixture.appState.transition(to: .idle))
    }

    @Test func meetingReservationBlocksOtherPreparesAndReleasesModels() async {
        let engine = FakeEngine()
        let fixture = makeFixture(parakeet: engine)
        #expect(await fixture.manager.prepare(.parakeet))
        #expect(fixture.appState.transition(to: .transcribingFile))
        #expect(fixture.manager.beginMeetingProcessing())
        #expect(await !(fixture.manager.prepare(.whisper)))
        await fixture.manager.releaseMeetingModels()
        #expect(await engine.unloadCallCount == 1)
        #expect(fixture.manager.status[.parakeet] == .ready)
        fixture.manager.endMeetingProcessing()
        #expect(fixture.appState.transition(to: .idle))
        #expect(await fixture.manager.prepare(.parakeet))
        #expect(await engine.prepareCallCount == 2)
    }

    /// M25 review fix: a second `prepare` while one is already in flight
    /// must join the existing download, never start a second concurrent
    /// `engine.prepare()` for the same files.
    @Test func concurrentPreparesJoinIntoOneEnginePrepare() async {
        let engine = FakeEngine()
        let manager = makeManager(parakeet: engine)

        async let first = manager.prepare(.parakeet)
        async let second = manager.prepare(.parakeet)
        let results = await (first, second)

        #expect(results.0)
        #expect(results.1)
        #expect(await engine.prepareCallCount == 1)
        #expect(manager.status[.parakeet] == .ready)
    }

    @Test func prepareOnAnAlreadyReadyEngineDoesNotPrepareAgain() async {
        let engine = FakeEngine()
        let manager = makeManager(parakeet: engine)
        _ = await manager.prepare(.parakeet)

        let result = await manager.prepare(.parakeet)

        #expect(result)
        #expect(await engine.prepareCallCount == 1)
        #expect(manager.status[.parakeet] == .ready)
    }

    @Test func removeDownloadRefusesWhileAPrepareIsInFlight() async {
        let engine = FakeEngine()
        let manager = makeManager(parakeet: engine)

        async let preparing = manager.prepare(.parakeet)
        // Give the prepare a moment to actually be in flight.
        try? await Task.sleep(for: .milliseconds(10))
        let removed = await manager.removeDownload(.parakeet)
        _ = await preparing

        #expect(!removed)
        #expect(manager.status[.parakeet] == .ready)
    }

    // MARK: - Unloading and deleting

    @Test func switchingEngineWhileIdleUnloadsThePreviousOneButKeepsItsFiles() async {
        let parakeet = FakeEngine()
        let whisper = FakeEngine()
        let fixture = makeFixture(parakeet: parakeet, whisper: whisper)
        let (manager, settings) = (fixture.manager, fixture.settings)
        _ = await manager.prepare(.parakeet)
        _ = await manager.prepare(.whisper)

        settings.transcriptionEngine = .whisper
        await manager.requestInactiveEngineUnload()

        #expect(await parakeet.unloadCallCount == 1)
        #expect(await whisper.unloadCallCount == 0)
        #expect(await parakeet.removeCallCount == 0)
        #expect(manager.status[.parakeet] == .ready)

        // The next use reloads it from disk through the normal prepare path.
        settings.transcriptionEngine = .parakeet
        #expect(await manager.prepare(.parakeet))
        #expect(await parakeet.prepareCallCount == 2)
        #expect(await parakeet.isReady)
    }

    @Test func observingTheSettingUnloadsAfterAnIdleSwitch() async {
        let parakeet = FakeEngine()
        let whisper = FakeEngine()
        let fixture = makeFixture(parakeet: parakeet, whisper: whisper)
        let (manager, settings) = (fixture.manager, fixture.settings)
        _ = await manager.prepare(.parakeet)
        manager.startMonitoring()

        settings.transcriptionEngine = .whisper

        #expect(await waitUntil { await parakeet.unloadCallCount == 1 })
        #expect(await whisper.unloadCallCount == 0)
    }

    @Test func aSwitchWhileBusyUnloadsOnlyOnceTheAppIsIdle() async {
        let parakeet = FakeEngine()
        let fixture = makeFixture(parakeet: parakeet)
        let (manager, settings, appState) = (fixture.manager, fixture.settings, fixture.appState)
        _ = await manager.prepare(.parakeet)
        manager.startMonitoring()
        #expect(appState.transition(to: .recording))

        settings.transcriptionEngine = .whisper
        try? await Task.sleep(for: .milliseconds(50))
        #expect(await parakeet.unloadCallCount == 0)

        #expect(appState.transition(to: .idle))
        #expect(await waitUntil { await parakeet.unloadCallCount == 1 })
    }

    @Test func memoryPressureWhileBusyIsDeferredUntilIdle() async {
        let parakeet = FakeEngine()
        let whisper = FakeEngine()
        let fixture = makeFixture(parakeet: parakeet, whisper: whisper)
        let (manager, settings, appState) = (fixture.manager, fixture.settings, fixture.appState)
        settings.transcriptionEngine = .whisper
        _ = await manager.prepare(.parakeet)
        _ = await manager.prepare(.whisper)
        manager.startMonitoring()
        #expect(appState.transition(to: .recording))

        await manager.requestInactiveEngineUnload()
        #expect(await parakeet.unloadCallCount == 0)

        #expect(appState.transition(to: .idle))
        #expect(await waitUntil { await parakeet.unloadCallCount == 1 })
        // Pressure never touches the engine the user has selected.
        #expect(await whisper.unloadCallCount == 0)
        #expect(await whisper.isReady)
    }

    @Test func anEngineTranscribingIsNotUnloadedUntilTheTranscriptionFinishes() async {
        let parakeet = FakeEngine(transcribeDelay: .milliseconds(200))
        let fixture = makeFixture(parakeet: parakeet)
        let (manager, settings) = (fixture.manager, fixture.settings)
        settings.transcriptionEngine = .whisper

        async let transcript = manager.transcribe([0], language: .auto, using: .parakeet)
        #expect(await waitUntil { await parakeet.events.contains("transcribe") })
        await manager.requestInactiveEngineUnload()
        // Checked while the transcription is still running; once it finishes
        // the deferred unload may run at any moment.
        #expect(await !parakeet.events.contains("unload"))
        #expect(await !parakeet.events.contains("transcribed"))
        _ = try? await transcript

        #expect(await waitUntil { await parakeet.unloadCallCount == 1 })
        #expect(await parakeet.events == ["prepare", "transcribe", "transcribed", "unload"])
    }

    @Test func anEngineBeingPreparedIsUnloadedOnceItsPrepareFinishes() async {
        let parakeet = FakeEngine()
        let fixture = makeFixture(parakeet: parakeet)
        let (manager, settings) = (fixture.manager, fixture.settings)
        settings.transcriptionEngine = .whisper

        async let preparing = manager.prepare(.parakeet)
        try? await Task.sleep(for: .milliseconds(10))
        await manager.requestInactiveEngineUnload()
        #expect(await parakeet.unloadCallCount == 0)
        _ = await preparing

        #expect(await waitUntil { await parakeet.unloadCallCount == 1 })
        try? await Task.sleep(for: .milliseconds(50))
        #expect(await parakeet.unloadCallCount == 1)
        #expect(await !parakeet.isReady)
    }

    @Test func aPrepareArrivingMidUnloadWaitsAndThenReloads() async {
        let parakeet = FakeEngine(unloadDelay: .milliseconds(60))
        let fixture = makeFixture(parakeet: parakeet)
        let (manager, settings) = (fixture.manager, fixture.settings)
        _ = await manager.prepare(.parakeet)
        settings.transcriptionEngine = .whisper

        async let unloading: Void = manager.requestInactiveEngineUnload()
        #expect(await waitUntil { await parakeet.events.contains("unload") })
        let reloaded = await manager.prepare(.parakeet)
        await unloading

        #expect(reloaded)
        #expect(await parakeet.events == ["prepare", "unload", "prepare"])
        #expect(await parakeet.isReady)
    }

    @Test func removeDownloadIsRefusedWhileTheAppIsBusyAndAllowedAfterwards() async {
        let parakeet = FakeEngine()
        let fixture = makeFixture(parakeet: parakeet)
        let (manager, appState) = (fixture.manager, fixture.appState)
        _ = await manager.prepare(.parakeet)
        #expect(appState.transition(to: .recording))

        #expect(manager.isInUse(.parakeet))
        #expect(await !manager.removeDownload(.parakeet))
        #expect(await parakeet.removeCallCount == 0)
        #expect(manager.status[.parakeet] == .ready)

        #expect(appState.transition(to: .idle))
        #expect(!manager.isInUse(.parakeet))
        #expect(await manager.removeDownload(.parakeet))
        #expect(await parakeet.removeCallCount == 1)
        #expect(manager.status[.parakeet] == .notDownloaded)
    }

    @Test func removeDownloadIsRefusedWhileThatEngineIsTranscribing() async {
        let parakeet = FakeEngine(transcribeDelay: .milliseconds(80))
        let manager = makeFixture(parakeet: parakeet).manager

        async let transcript = manager.transcribe([0], language: .auto, using: .parakeet)
        #expect(await waitUntil { await parakeet.events.contains("transcribe") })
        let removed = await manager.removeDownload(.parakeet)
        _ = try? await transcript

        #expect(!removed)
        #expect(await parakeet.removeCallCount == 0)
    }

    @Test func unloadingNotifiesSoCachesCanDropTheirState() async {
        let parakeet = FakeEngine()
        let fixture = makeFixture(parakeet: parakeet)
        let (manager, settings) = (fixture.manager, fixture.settings)
        _ = await manager.prepare(.parakeet)
        var unloaded: [TranscriptionEngineKind] = []
        manager.onEngineUnloaded = { unloaded.append($0) }
        settings.transcriptionEngine = .whisper

        await manager.requestInactiveEngineUnload()

        #expect(unloaded == [.parakeet])
    }
}
