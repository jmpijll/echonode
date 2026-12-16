@testable import EchoNode
import Foundation
import Synchronization
import Testing

private actor WarmupPolisher: DictationModelPrewarming {
    nonisolated let isAvailable: Bool
    private(set) var prepared: [UUID] = []
    private(set) var discarded: [UUID] = []
    private var suspension: CheckedContinuation<Void, Never>?
    var suspends = false

    init(available: Bool = true) {
        isAvailable = available
    }

    func prewarm(recordingID: UUID) async {
        prepared.append(recordingID)
        if suspends {
            await withCheckedContinuation { suspension = $0 }
        }
    }

    func discardPrewarm(recordingID: UUID) {
        discarded.append(recordingID)
    }

    func suspendNextCall() {
        suspends = true
    }

    func resume() {
        suspends = false
        suspension?.resume()
        suspension = nil
    }
}

private actor WarmupVAD: VoiceActivityPreparing {
    private(set) var modes: [Bool] = []
    private(set) var cancelled = false
    func prepare(whisperMode: Bool) async throws {
        modes.append(whisperMode)
        do {
            try await Task.sleep(for: .seconds(60))
        } catch {
            cancelled = Task.isCancelled
        }
    }
}

@MainActor struct DictationPrewarmerTests {
    private func settle(_ condition: @escaping () async -> Bool) async {
        for _ in 0 ..< 1000 {
            if await condition() {
                return
            }
            await Task.yield()
        }
        Issue.record("Warm-up did not reach the expected state")
    }

    @Test func disabledOrUnavailablePolishDoesNoSpeculativeWork() async {
        let available = WarmupPolisher()
        let off = DictationPrewarmer(appState: AppState(), polisher: available, allowsPrewarming: { true })
        off.beginRecording(intensity: .off)
        let unavailable = WarmupPolisher(available: false)
        let missing = DictationPrewarmer(appState: AppState(), polisher: unavailable, allowsPrewarming: { true })
        missing.beginRecording(intensity: .standard)
        await Task.yield()
        #expect(await available.prepared.isEmpty)
        #expect(await unavailable.prepared.isEmpty)
    }

    @Test func existingPressureSkipsBothModelsAndNormalPressureAllowsTheNextRecording() async {
        let isMemoryPressureNormal = Mutex(false)
        let polisher = WarmupPolisher()
        let vad = WarmupVAD()
        let warmer = DictationPrewarmer(appState: AppState(), polisher: polisher) {
            isMemoryPressureNormal.withLock { $0 }
        }
        warmer.beginRecording(intensity: .standard)
        warmer.preloadVAD(vad, whisperMode: false)
        await Task.yield()
        #expect(await polisher.prepared.isEmpty)
        #expect(await vad.modes.isEmpty)
        isMemoryPressureNormal.withLock { $0 = true }
        warmer.beginRecording(intensity: .standard)
        await settle { await polisher.prepared.count == 1 }
        warmer.memoryPressureChanged()
    }

    @Test func commandWarmupIsIndependentOfDisabledDictationCleanup() async {
        let state = AppState()
        let dictation = WarmupPolisher()
        let command = WarmupPolisher()
        let dictationWarmer = DictationPrewarmer(appState: state, polisher: dictation, allowsPrewarming: { true })
        let commandWarmer = DictationPrewarmer(appState: state, polisher: command, allowsPrewarming: { true })
        #expect(state.transition(to: .recording))
        dictationWarmer.beginRecording(intensity: .off)
        commandWarmer.beginRecording(intensity: .standard)
        await settle { await command.prepared.count == 1 }
        #expect(await dictation.prepared.isEmpty)
        #expect(state.transition(to: .idle))
        await settle { await !command.discarded.isEmpty }
    }

    @Test func immediatePressurePreventsQueuedWarmupsFromStarting() async {
        let polisher = WarmupPolisher()
        let vad = WarmupVAD()
        let warmer = DictationPrewarmer(appState: AppState(), polisher: polisher, allowsPrewarming: { true })
        warmer.beginRecording(intensity: .standard)
        warmer.preloadVAD(vad, whisperMode: false)
        warmer.memoryPressureChanged()
        await Task.yield()
        #expect(await polisher.prepared.isEmpty)
        #expect(await vad.modes.isEmpty)
    }

    @Test func warmupSurvivesReleaseAndIsDiscardedWhenTheDictationEnds() async throws {
        let state = AppState()
        let polisher = WarmupPolisher()
        let warmer = DictationPrewarmer(appState: state, polisher: polisher, allowsPrewarming: { true })
        #expect(state.transition(to: .recording))
        warmer.beginRecording(intensity: .standard)
        await settle { await polisher.prepared.count == 1 }
        let id = try #require(await polisher.prepared.first)
        #expect(state.transition(to: .transcribing))
        await Task.yield()
        #expect(await polisher.discarded.isEmpty)
        #expect(state.transition(to: .idle))
        await settle { await polisher.discarded.contains(id) }
    }

    @Test func pressureCancelsVADAndDiscardsOnlyItsOwnRecordingWarmup() async throws {
        let polisher = WarmupPolisher()
        await polisher.suspendNextCall()
        let warmer = DictationPrewarmer(appState: AppState(), polisher: polisher, allowsPrewarming: { true })
        let vad = WarmupVAD()
        warmer.beginRecording(intensity: .standard)
        warmer.preloadVAD(vad, whisperMode: true)
        await settle {
            let prepared = await polisher.prepared
            let modes = await vad.modes
            return prepared.count == 1 && modes == [true]
        }
        let first = try #require(await polisher.prepared.first)
        warmer.memoryPressureChanged()
        await settle { await vad.cancelled }
        await polisher.resume()
        warmer.beginRecording(intensity: .light)
        await settle { await polisher.prepared.count == 2 }
        let second = try #require(await polisher.prepared.last)
        #expect(first != second)
        await settle { await polisher.discarded.contains(first) }
        #expect(await !polisher.discarded.contains(second))
        warmer.memoryPressureChanged()
    }
}
