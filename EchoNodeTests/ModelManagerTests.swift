@testable import EchoNode
import Foundation
import Testing

/// A controllable `TranscriptionEngine` for exercising `ModelManager`'s
/// prepare lifecycle without any real model — the real engines can't run in
/// tests or CI (no models on disk, no network allowed).
actor FakeEngine: TranscriptionEngine {
    private(set) var prepareCallCount = 0
    private(set) var unloadCallCount = 0
    private(set) var removeCallCount = 0
    /// Every lifecycle call in the order it happened.
    private(set) var events: [String] = []
    private var ready = false
    private var filesOnDisk = false
    private let transcribeDelay: Duration
    private let unloadDelay: Duration
    private let prepareDelay: Duration
    private let blockRemoval: Bool
    private let blockUnload: Bool
    private let blockPrepare: Bool
    /// Returned from `removeDownload`; when set, deletion leaves files behind
    /// unless `deleteFilesOnFailedRemoval` says otherwise.
    private var removalError: (any Error)?
    private let deleteFilesOnFailedRemoval: Bool
    private var removalWaiter: CheckedContinuation<Void, Never>?
    private var unloadWaiter: CheckedContinuation<Void, Never>?
    /// Set when `finishUnload()` runs before `unload()` has parked: the "unload"
    /// event is recorded before the sleep, so a test can release it that early.
    private var unloadReleasedEarly = false
    private var prepareWaiter: CheckedContinuation<Void, Never>?
    private(set) var prepareIsSuspended = false

    init(
        transcribeDelay: Duration = .zero,
        unloadDelay: Duration = .zero,
        prepareDelay: Duration = .milliseconds(50),
        blockRemoval: Bool = false,
        blockUnload: Bool = false,
        blockPrepare: Bool = false,
        removalError: (any Error)? = nil,
        deleteFilesOnFailedRemoval: Bool = false
    ) {
        self.transcribeDelay = transcribeDelay
        self.unloadDelay = unloadDelay
        self.prepareDelay = prepareDelay
        self.blockRemoval = blockRemoval
        self.blockUnload = blockUnload
        self.blockPrepare = blockPrepare
        self.removalError = removalError
        self.deleteFilesOnFailedRemoval = deleteFilesOnFailedRemoval
    }

    var isReady: Bool {
        ready
    }

    var hasModelFilesOnDisk: Bool {
        filesOnDisk
    }

    func prepare(progress: @escaping @Sendable (Double) -> Void) async throws {
        prepareCallCount += 1
        events.append("prepare")
        if blockPrepare {
            prepareIsSuspended = true
            await withCheckedContinuation { prepareWaiter = $0 }
            prepareIsSuspended = false
        }
        // Keeps an ordinary prepare in flight long enough for callers that
        // inspect concurrent state; tests that need an exact point gate it
        // with `blockPrepare` instead of relying on this delay.
        try await Task.sleep(for: prepareDelay)
        ready = true
        filesOnDisk = true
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
        if blockUnload {
            if unloadReleasedEarly {
                unloadReleasedEarly = false
            } else {
                await withCheckedContinuation { unloadWaiter = $0 }
            }
        }
        unloadCallCount += 1
        ready = false
    }

    var modelDirectory: URL? {
        nil
    }

    func removeDownload(knownDirectory _: URL?) async throws {
        removeCallCount += 1
        events.append("remove")
        if blockRemoval {
            await withCheckedContinuation { removalWaiter = $0 }
        }
        if let removalError {
            if deleteFilesOnFailedRemoval {
                filesOnDisk = false
                ready = false
            }
            throw removalError
        }
        ready = false
        filesOnDisk = false
    }

    func finishRemoval() {
        removalWaiter?.resume()
        removalWaiter = nil
    }

    func finishUnload() {
        guard let unloadWaiter else {
            unloadReleasedEarly = true
            return
        }
        unloadWaiter.resume()
        self.unloadWaiter = nil
    }

    func finishPrepare() {
        prepareWaiter?.resume()
        prepareWaiter = nil
    }

    func clearRemovalError() {
        removalError = nil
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
    struct Fixture {
        let manager: ModelManager
        let settings: SettingsStore
        let appState: AppState
    }

    func makeFixture(parakeet: FakeEngine = FakeEngine(), whisper: FakeEngine = FakeEngine()) -> Fixture {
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

    /// Yields until `condition` holds. The monotonic deadline is a failure
    /// bound only — no sleep length is a timing assumption.
    func waitUntil(_ condition: () async -> Bool) async -> Bool {
        let deadline = ContinuousClock.now + .seconds(2)
        while ContinuousClock.now < deadline {
            if await condition() {
                return true
            }
            await Task.yield()
        }
        return await condition()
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
        let engine = FakeEngine(blockPrepare: true)
        let manager = makeManager(parakeet: engine)

        async let first = manager.prepare(.parakeet)
        #expect(await waitUntil { await engine.prepareIsSuspended })
        async let second = manager.prepare(.parakeet)
        // `prepare` registers its in-flight entry before its first suspension,
        // so both callers attach to the same preparation with no timing
        // assumption; wait until both waiters are registered before releasing.
        #expect(await waitUntil { manager.inFlightPrepares[.parakeet]?.waiterCount == 2 })

        await engine.finishPrepare()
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
        let engine = FakeEngine(blockPrepare: true)
        let manager = makeManager(parakeet: engine)

        async let preparing = manager.prepare(.parakeet)
        // The gate is the synchronization point: no timing assumption.
        #expect(await waitUntil { await engine.prepareIsSuspended })
        let removed = await manager.removeDownload(.parakeet)
        await engine.finishPrepare()
        _ = await preparing

        #expect(!removed)
        #expect(manager.status[.parakeet] == .ready)
    }
}
