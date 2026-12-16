@testable import EchoNode
import Foundation
import SwiftData
import Synchronization
import Testing

/// Fault-injection tests for History durability, RecordingFiles unlink failures,
/// degraded SwiftData fallback, and `AppLifecycleTasks` teardown.
@MainActor
struct HistoryDurabilityTests {
    private struct SyntheticFailure: Error {}

    private func makeContainer() throws -> ModelContainer {
        try ModelContainer(for: DictationHistoryEntry.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    }

    private func makeDirectory() throws -> URL {
        try GeneratedAudioFile.makeDirectory().appending(path: "Recordings", directoryHint: .isDirectory)
    }

    // MARK: - Commit metadata before deleting audio

    @Test func failedSaveDuringDeletePreservesAudioFileAndRowInStore() async throws {
        let container = try makeContainer()
        let directory = try makeDirectory()
        let files = RecordingFiles(directory: directory)
        let failSaves = Mutex(false)
        let store = HistoryStore(
            context: container.mainContext,
            recordings: files,
            keepsRecordings: { true },
            saveContext: { context in
                if failSaves.withLock({ $0 }) {
                    throw SyntheticFailure()
                }
                try context.save()
            }
        )

        let entry = store.record(
            text: "keep my audio", rawText: "keep my audio", targetAppBundleID: nil,
            duration: 1, engine: "parakeet", audio: KeptRecordingsRig.audio
        )
        await store.settleRecordingWrites()
        let audioName = try #require(entry.audioFileName)
        #expect(files.contains(audioName))
        let revisionBefore = store.recordingsRevision

        failSaves.withLock { $0 = true }
        let deleted = store.delete(entry)

        #expect(!deleted)
        #expect(!store.lastSaveSucceeded)
        #expect(files.contains(audioName), "audio file must never be unlinked when DB save fails")
        #expect(store.recordingsRevision == revisionBefore)
        let freshEntries = try ModelContext(container).fetch(FetchDescriptor<DictationHistoryEntry>())
        #expect(freshEntries.map(\.text) == ["keep my audio"])
        #expect(freshEntries.map(\.audioFileName) == [audioName])
    }

    @Test func failedSaveDuringDeleteAllPreservesRowsAudioLinksAndFilesInFreshContext() async throws {
        let container = try makeContainer()
        let directory = try makeDirectory()
        let files = RecordingFiles(directory: directory)
        let failSaves = Mutex(false)
        let store = HistoryStore(
            context: container.mainContext,
            recordings: files,
            keepsRecordings: { true },
            saveContext: { context in
                if failSaves.withLock({ $0 }) {
                    throw SyntheticFailure()
                }
                try context.save()
            }
        )

        let first = store.record(
            text: "one", rawText: "one", targetAppBundleID: nil,
            duration: 1, engine: "parakeet", audio: KeptRecordingsRig.audio
        )
        let second = store.record(
            text: "two", rawText: "two", targetAppBundleID: nil,
            duration: 1, engine: "parakeet", audio: KeptRecordingsRig.audio
        )
        await store.settleRecordingWrites()
        let firstName = try #require(first.audioFileName)
        let secondName = try #require(second.audioFileName)
        let revisionBefore = store.recordingsRevision

        failSaves.withLock { $0 = true }
        let cleared = await store.deleteAll()

        #expect(!cleared)
        #expect(!store.lastSaveSucceeded)
        #expect(files.contains(firstName))
        #expect(files.contains(secondName))
        #expect(store.recordingsRevision == revisionBefore)
        let freshEntries = try ModelContext(container).fetch(FetchDescriptor<DictationHistoryEntry>())
        #expect(Set(freshEntries.map(\.text)) == ["one", "two"])
        #expect(Set(freshEntries.compactMap(\.audioFileName)) == [firstName, secondName])
    }

    @Test func failedAudioUnlinkIsSurfacedAndRetriedOnNextReconcile() async throws {
        let container = try makeContainer()
        let directory = try makeDirectory()
        let blockDeletes = Mutex(true)
        let files = RecordingFiles(
            directory: directory,
            removeItem: { url in
                if blockDeletes.withLock({ $0 }) {
                    throw SyntheticFailure()
                }
                try FileManager.default.removeItem(at: url)
            }
        )
        let store = HistoryStore(context: container.mainContext, recordings: files, keepsRecordings: { true })
        let entry = store.record(
            text: "retry unlink", rawText: "retry unlink", targetAppBundleID: nil,
            duration: 1, engine: "parakeet", audio: KeptRecordingsRig.audio
        )
        await store.settleRecordingWrites()
        let name = try #require(entry.audioFileName)

        // Row deletion commits, but the unlink fails: file stays on disk and
        // becomes unlinked so the next reconcile retries it cleanly.
        #expect(store.delete(entry))
        #expect(files.contains(name))
        #expect(!files.remove(name))

        blockDeletes.withLock { $0 = false }
        await store.reconcileRecordings()
        #expect(!files.contains(name))
    }

    @Test func failedFetchInDeleteUnlinkedRecordingsFailsClosedAndKeepsAudio() async throws {
        let container = try makeContainer()
        let directory = try makeDirectory()
        let files = RecordingFiles(directory: directory)
        let failFetches = Mutex(false)
        let store = HistoryStore(
            context: container.mainContext,
            recordings: files,
            keepsRecordings: { true },
            fetchEntries: { context, descriptor in
                if failFetches.withLock({ $0 }) {
                    throw SyntheticFailure()
                }
                return try context.fetch(descriptor)
            }
        )
        let linked = store.record(
            text: "linked", rawText: "linked", targetAppBundleID: nil,
            duration: 1, engine: "parakeet", audio: KeptRecordingsRig.audio
        )
        await store.settleRecordingWrites()
        let linkedName = try #require(linked.audioFileName)

        failFetches.withLock { $0 = true }
        let swept = await store.deleteUnlinkedRecordings()

        #expect(!swept)
        #expect(files.contains(linkedName), "a fetch error must never be treated as an empty history")
    }

    // MARK: - Degraded storage

    @Test func storageContainerFallsBackWithoutTrappingAndMarksVolatileOnDiskFailure() {
        let persistentFallback = AppDependencies.makeStorageContainer(
            inMemory: false,
            openPersistent: { _ in throw SyntheticFailure() }
        )
        #expect(persistentFallback.isVolatile)

        let minimalFallback = AppDependencies.makeStorageContainer(
            inMemory: false,
            openPersistent: { _ in throw SyntheticFailure() },
            openInMemory: { _ in throw SyntheticFailure() }
        )
        #expect(minimalFallback.isVolatile)
    }

    @Test func volatileFallbackIsolatesHistoryStoreFromPersistentRecordingsDirectory() async throws {
        let suiteName = "test.volatile.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let tempDirectory = try GeneratedAudioFile.makeDirectory()
        let recordings = RecordingFiles(directory: tempDirectory.appending(path: "Recordings", directoryHint: .isDirectory))
        let existingFirst = try recordings.write(KeptRecordingsRig.audio)
        let existingSecond = try recordings.write(KeptRecordingsRig.audio)
        let settings = SettingsStore(defaults: defaults, hasCustomShortcut: { false })
        settings.keepRecordings = true

        let dependencies = AppDependencies(
            settings: settings,
            permissions: PermissionsService { (.notDetermined, .notDetermined) },
            modelContainer: AppDependencies.makeModelContainer(inMemory: true),
            isUsingVolatileStorage: true,
            voiceEnrollment: VoiceEnrollmentStore(fileURL: tempDirectory.appending(path: "enrollment.f32")),
            recordings: recordings,
            recordingRecovery: RecordingRecovery(baseDirectory: tempDirectory),
            startsServices: false
        )

        #expect(dependencies.isUsingVolatileStorage)
        #expect(!dependencies.history.isPersistent)
        #expect(dependencies.history.recordings == nil)

        // Even with an empty in-memory DB, neither reconcile nor deleteAll may
        // touch kept recordings belonging to the real on-disk DB.
        await dependencies.history.reconcileRecordings()
        await dependencies.history.deleteAll()
        settings.keepRecordings = false
        await dependencies.history.reconcileRecordings()

        #expect(recordings.contains(existingFirst))
        #expect(recordings.contains(existingSecond))
    }

    // MARK: - Explicit background lifecycle owner

    @Test func appLifecycleTasksCancelsPeriodicReconciliationAndLaunchWorkOnStop() async {
        let sleepGate = AsyncGate()
        let launchGate = AsyncGate()
        let reconcileCount = Mutex(0)
        let launchCancelled = Mutex(false)

        let lifecycle = AppLifecycleTasks(
            reconcileInterval: .seconds(60),
            sleep: { _ in
                try await sleepGate.waitCancellable()
            }
        )

        lifecycle.startReconciliation {
            reconcileCount.withLock { $0 += 1 }
        }
        lifecycle.startLaunchWork {
            do {
                try await launchGate.waitCancellable()
            } catch {
                launchCancelled.withLock { $0 = true }
            }
        }

        await sleepGate.waitUntilWaiting()
        await launchGate.waitUntilWaiting()
        #expect(lifecycle.hasActiveTasks)
        #expect(reconcileCount.withLock { $0 } == 1)

        await lifecycle.stop()

        #expect(!lifecycle.hasActiveTasks)
        #expect(launchCancelled.withLock { $0 })
        #expect(reconcileCount.withLock { $0 } == 1, "no further reconciliation runs after cancellation")
    }

    @Test func replacingARunningLifecycleTaskKeepsItJoinableOnStop() async {
        let firstUnwindGate = ManualReleaseGate()
        let secondGate = AsyncGate()
        let firstFinished = Mutex(false)
        let secondFinished = Mutex(false)
        let lifecycle = AppLifecycleTasks()

        lifecycle.startLaunchWork {
            await firstUnwindGate.waitIgnoringCancellation()
            firstFinished.withLock { $0 = true }
        }
        await firstUnwindGate.waitUntilEntered()

        // Replacing cancels the first task, which still needs to unwind.
        lifecycle.startLaunchWork {
            _ = try? await secondGate.waitCancellable()
            secondFinished.withLock { $0 = true }
        }
        await secondGate.waitUntilWaiting()

        let stopTask = Task { await lifecycle.stop() }
        // Give `stop()` a moment to cancel the second task while the first is still unwinding.
        for _ in 0 ..< 20 where !secondFinished.withLock({ $0 }) {
            await Task.yield()
        }
        #expect(secondFinished.withLock { $0 })
        #expect(!firstFinished.withLock { $0 })
        #expect(lifecycle.hasActiveTasks, "replaced task must remain tracked until it finishes")

        await firstUnwindGate.release()
        await stopTask.value

        #expect(firstFinished.withLock { $0 })
        #expect(!lifecycle.hasActiveTasks)
    }

    @Test func preCancelledLaunchWorkNeverRunsItsBody() async {
        let ran = Mutex(false)
        let lifecycle = AppLifecycleTasks()

        lifecycle.startLaunchWork {
            ran.withLock { $0 = true }
        }
        lifecycle.cancel()
        await lifecycle.wait()

        #expect(!ran.withLock { $0 })
        #expect(!lifecycle.hasActiveTasks)
    }
}

/// Cancellable wait primitive for deterministic lifecycle-cancellation tests.
private actor AsyncGate {
    private var waiting = false
    private var waitWatchers: [CheckedContinuation<Void, Never>] = []
    private var sleeper: CheckedContinuation<Void, any Error>?

    func waitUntilWaiting() async {
        guard !waiting else { return }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            waitWatchers.append(continuation)
        }
    }

    func waitCancellable() async throws {
        try await withTaskCancellationHandler {
            try await suspendUntilCancelled()
        } onCancel: {
            Task { await self.cancelSleeper() }
        }
    }

    private func suspendUntilCancelled() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            if Task.isCancelled {
                continuation.resume(throwing: CancellationError())
                return
            }
            sleeper = continuation
            waiting = true
            for watcher in waitWatchers {
                watcher.resume()
            }
            waitWatchers = []
        }
    }

    private func cancelSleeper() {
        sleeper?.resume(throwing: CancellationError())
        sleeper = nil
    }
}

/// Non-cancellable gate simulating a task performing cleanup work after cancel.
private actor ManualReleaseGate {
    private var entered = false
    private var released = false
    private var entryWatchers: [CheckedContinuation<Void, Never>] = []
    private var waiter: CheckedContinuation<Void, Never>?

    func waitUntilEntered() async {
        guard !entered else { return }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            entryWatchers.append(continuation)
        }
    }

    func waitIgnoringCancellation() async {
        entered = true
        for watcher in entryWatchers {
            watcher.resume()
        }
        entryWatchers = []
        guard !released else { return }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            waiter = continuation
        }
    }

    func release() {
        released = true
        waiter?.resume()
        waiter = nil
    }
}
