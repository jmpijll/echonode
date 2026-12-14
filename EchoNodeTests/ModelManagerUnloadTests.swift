@testable import EchoNode
import Foundation
import Testing

private struct RemovalFailure: Error {}

@MainActor extension ModelManagerTests {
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

        // The real settings observer records the switch and runs a sweep; while
        // the app is busy it must release nothing and stay pending.
        settings.transcriptionEngine = .whisper
        #expect(await waitUntil { manager.unloadSweepPending })
        #expect(await parakeet.unloadCallCount == 0)

        // The idle transition is the observer's own trigger, not a manual sweep.
        #expect(appState.transition(to: .idle))
        #expect(await waitUntil { await parakeet.unloadCallCount == 1 })
        #expect(await parakeet.events == ["prepare", "unload"], "exactly one unload")

        // A further sweep must not release the same engine twice.
        await manager.requestInactiveEngineUnload()
        #expect(await parakeet.unloadCallCount == 1)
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
        let parakeet = FakeEngine(blockPrepare: true)
        let fixture = makeFixture(parakeet: parakeet)
        let (manager, settings) = (fixture.manager, fixture.settings)
        settings.transcriptionEngine = .whisper

        async let preparing = manager.prepare(.parakeet)
        // The gate is the synchronization point: no timing assumption.
        #expect(await waitUntil { await parakeet.prepareIsSuspended })
        await manager.requestInactiveEngineUnload()
        #expect(await parakeet.unloadCallCount == 0)
        await parakeet.finishPrepare()
        _ = await preparing

        #expect(await waitUntil { await parakeet.unloadCallCount == 1 })
        #expect(await parakeet.events == ["prepare", "unload"], "exactly one deferred unload")
        #expect(await !parakeet.isReady)
    }

    @Test func aPrepareArrivingMidUnloadWaitsAndThenReloads() async {
        let parakeet = FakeEngine(blockUnload: true)
        let fixture = makeFixture(parakeet: parakeet)
        let (manager, settings) = (fixture.manager, fixture.settings)
        _ = await manager.prepare(.parakeet)
        settings.transcriptionEngine = .whisper
        var reachedUnloadWait = false
        manager.prepareWillWaitForUnloadForTesting = { _ in reachedUnloadWait = true }

        async let unloading: Void = manager.requestInactiveEngineUnload()
        #expect(await waitUntil { await parakeet.events.contains("unload") })
        let queued = Task { await manager.prepare(.parakeet) }
        #expect(await waitUntil { reachedUnloadWait })
        await parakeet.finishUnload()
        let reloaded = await queued.value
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

    @Test func removeDownloadIsRefusedWhileAnUnloadIsInFlight() async {
        let parakeet = FakeEngine(blockUnload: true)
        let fixture = makeFixture(parakeet: parakeet)
        let (manager, settings) = (fixture.manager, fixture.settings)
        _ = await manager.prepare(.parakeet)
        settings.transcriptionEngine = .whisper

        async let unloading: Void = manager.requestInactiveEngineUnload()
        #expect(await waitUntil { await parakeet.events.contains("unload") })
        #expect(manager.isInUse(.parakeet))
        #expect(await !manager.removeDownload(.parakeet))
        #expect(await parakeet.removeCallCount == 0)

        await parakeet.finishUnload()
        await unloading
        #expect(!manager.isInUse(.parakeet))
        #expect(await manager.removeDownload(.parakeet))
    }

    @Test func aPrepareCancelledWhileWaitingForAnUnloadNeverLoads() async {
        let parakeet = FakeEngine(blockUnload: true)
        let fixture = makeFixture(parakeet: parakeet)
        let (manager, settings) = (fixture.manager, fixture.settings)
        _ = await manager.prepare(.parakeet)
        let preparedBefore = await parakeet.prepareCallCount
        settings.transcriptionEngine = .whisper
        var reachedUnloadWait = false
        manager.prepareWillWaitForUnloadForTesting = { _ in reachedUnloadWait = true }

        async let unloading: Void = manager.requestInactiveEngineUnload()
        #expect(await waitUntil { await parakeet.events.contains("unload") })
        let queued = Task { await manager.prepare(.parakeet) }
        #expect(await waitUntil { reachedUnloadWait })
        queued.cancel()
        await parakeet.finishUnload()
        await unloading

        #expect(await !(queued.value))
        #expect(await parakeet.prepareCallCount == preparedBefore)
        #expect(!manager.isInUse(.parakeet))
    }

    @Test func unloadQueuedPrepareAndConcurrentRemovalNeverOverlap() async {
        let parakeet = FakeEngine(blockUnload: true)
        let fixture = makeFixture(parakeet: parakeet)
        let (manager, settings) = (fixture.manager, fixture.settings)
        _ = await manager.prepare(.parakeet)
        settings.transcriptionEngine = .whisper
        var reachedUnloadWait = false
        manager.prepareWillWaitForUnloadForTesting = { _ in reachedUnloadWait = true }

        async let unloading: Void = manager.requestInactiveEngineUnload()
        #expect(await waitUntil { await parakeet.events.contains("unload") })
        let queued = Task { await manager.prepare(.parakeet) }
        #expect(await waitUntil { reachedUnloadWait })

        // The queued prepare is not registered yet, but the unload owns the
        // engine: removal must still refuse instead of deleting files mid-wait.
        #expect(await !manager.removeDownload(.parakeet))
        #expect(await parakeet.removeCallCount == 0)

        await parakeet.finishUnload()
        #expect(await queued.value)
        await unloading
        #expect(manager.status[.parakeet] == .ready)

        #expect(await manager.removeDownload(.parakeet))
        #expect(await parakeet.removeCallCount == 1)
    }

    @Test func removeDownloadIsRefusedWhileAnAbandonedPrepareIsStillInTheEngine() async {
        let parakeet = FakeEngine(blockPrepare: true)
        let fixture = makeFixture(parakeet: parakeet)
        let (manager, settings) = (fixture.manager, fixture.settings)

        let preparing = Task { await manager.prepare(.parakeet) }
        #expect(await waitUntil { await parakeet.prepareIsSuspended })
        preparing.cancel()
        #expect(await !(preparing.value))

        #expect(manager.isInUse(.parakeet), "the abandoned SDK task may still write model files")
        #expect(await !manager.removeDownload(.parakeet))
        #expect(await parakeet.removeCallCount == 0)
        #expect(settings.isModelReady(for: .parakeet) == false)

        await parakeet.finishPrepare()
        #expect(await waitUntil { !manager.isInUse(.parakeet) })
        #expect(await manager.removeDownload(.parakeet))
        #expect(await parakeet.removeCallCount == 1)
    }

    @Test func aFailedRemovalThatLeavesFilesKeepsTheFailedStateAndCanBeRetried() async {
        let parakeet = FakeEngine(removalError: RemovalFailure())
        let fixture = makeFixture(parakeet: parakeet)
        let (manager, settings) = (fixture.manager, fixture.settings)
        #expect(await manager.prepare(.parakeet))
        #expect(settings.isModelReady(for: .parakeet))

        #expect(await !manager.removeDownload(.parakeet))

        guard case .failed = manager.status[.parakeet] else {
            Issue.record("expected a failed removal status")
            return
        }
        #expect(manager.offersRemoveDownload(.parakeet))
        #expect(settings.isModelReady(for: .parakeet), "files are still on disk, so readiness stays truthful")

        await parakeet.clearRemovalError()
        #expect(await manager.removeDownload(.parakeet))
        #expect(manager.status[.parakeet] == .notDownloaded)
        #expect(!manager.offersRemoveDownload(.parakeet))
        #expect(!settings.isModelReady(for: .parakeet))
    }

    @Test func aFailedRemovalThatDeletedEverythingReportsNotDownloaded() async {
        let parakeet = FakeEngine(removalError: RemovalFailure(), deleteFilesOnFailedRemoval: true)
        let fixture = makeFixture(parakeet: parakeet)
        let (manager, settings) = (fixture.manager, fixture.settings)
        #expect(await manager.prepare(.parakeet))

        #expect(await !manager.removeDownload(.parakeet))

        #expect(manager.status[.parakeet] == .notDownloaded)
        #expect(!manager.offersRemoveDownload(.parakeet))
        #expect(!settings.isModelReady(for: .parakeet))
    }

    @Test func whisperReportsLeftoverTokenizerFilesAsDownloadableState() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let tokenizer = WhisperTokenizerStorage(modelsDirectory: root).repositoryDirectory
        try FileManager.default.createDirectory(at: tokenizer, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: tokenizer.appending(path: "tokenizer.json"))

        let engine = WhisperKitTranscriptionEngine(modelsDirectory: root)
        #expect(await engine.hasModelFilesOnDisk)
        #expect(await engine.hasModelFilesOnDisk(knownDirectory: nil))

        try await engine.removeDownload(knownDirectory: nil)

        #expect(await !engine.hasModelFilesOnDisk)
        #expect(await !engine.hasModelFilesOnDisk(knownDirectory: nil))
    }

    @Test func duplicateStartUnloadReusesInFlightTaskWithoutTrapping() async {
        let parakeet = FakeEngine(blockUnload: true)
        let fixture = makeFixture(parakeet: parakeet)
        let manager = fixture.manager
        #expect(await manager.prepare(.parakeet))

        let first = manager.startUnload(.parakeet, engine: parakeet)
        let second = manager.startUnload(.parakeet, engine: parakeet)
        #expect(await waitUntil { await parakeet.events.contains("unload") })

        await parakeet.finishUnload()
        await first.value
        await second.value

        #expect(await parakeet.unloadCallCount == 1)
        #expect(!manager.isInUse(.parakeet))
    }
}
