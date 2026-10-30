import Darwin
import Dispatch
import Foundation

/// Speculative work only. Normal transcription and polish remain available
/// when pressure prevents warming, and microphone startup never awaits it.
@MainActor final class DictationPrewarmer {
    private let keepWarm: PolishKeepWarm?
    private let polisher: any DictationModelPrewarming
    private let allowsPrewarming: @MainActor () -> Bool
    private var polishTask: Task<Void, Never>?
    private var vadTask: Task<Void, Never>?
    private var recordingID: UUID?
    private var pressureSource: (any DispatchSourceMemoryPressure)?

    init(
        appState: AppState, polisher: any DictationModelPrewarming,
        keepWarm: PolishKeepWarm? = nil,
        allowsPrewarming: @escaping @MainActor () -> Bool = DictationPrewarmer.memoryPressureIsNormal
    ) {
        self.keepWarm = keepWarm
        self.polisher = polisher
        self.allowsPrewarming = allowsPrewarming
        appState.observePhase { [weak self] phase in
            if phase == .idle {
                self?.cancelPolish()
            }
        }
    }

    convenience init(appState: AppState, polisher: FoundationModelsPolisher, settings: SettingsStore) {
        let keepWarm = PolishKeepWarm(model: polisher, settings: settings, isIdle: { appState.phase == .idle })
        self.init(appState: appState, polisher: polisher, keepWarm: keepWarm)
    }

    isolated deinit {
        polishTask?.cancel()
        vadTask?.cancel()
        pressureSource?.cancel()
        if let id = recordingID {
            let polisher = polisher
            Task { await polisher.discardPrewarm(recordingID: id) }
        }
    }

    func startMonitoring() {
        guard pressureSource == nil else { return }
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        source.setEventHandler { [weak self] in
            Task { @MainActor [weak self] in self?.memoryPressureChanged() }
        }
        keepWarm?.startMonitoring()
        source.resume()
        pressureSource = source
    }

    func beginRecording(intensity: CleanupIntensity) {
        cancelPolish()
        let shouldPrewarm = keepWarm?.recordingStarted() ?? true
        guard intensity != .off, shouldPrewarm, allowsPrewarming(), polisher.isAvailable else { return }
        let id = UUID()
        recordingID = id
        let polisher = polisher
        polishTask = Task {
            guard !Task.isCancelled else { return }
            await polisher.prewarm(recordingID: id)
            // Cancellation can arrive while crossing to the polisher's actor.
            if Task.isCancelled {
                await polisher.discardPrewarm(recordingID: id)
            }
        }
    }

    func completedDictation(intensity: CleanupIntensity) {
        keepWarm?.completedDictation(intensity: intensity)
    }

    func preloadVAD(_ vad: any VoiceActivityPreparing, whisperMode: Bool) {
        guard allowsPrewarming() else { return }
        vadTask?.cancel()
        vadTask = Task {
            do {
                try Task.checkCancellation()
                try await vad.prepare(whisperMode: whisperMode)
            } catch {
                if !Task.isCancelled {
                    Log.audio.warning("VAD prewarm failed; detection will retry on demand: \(error.localizedDescription, privacy: .public)")
                }
            }
        }
    }

    func memoryPressureChanged() {
        keepWarm?.stop()
        cancelPolish()
        vadTask?.cancel()
        vadTask = nil
    }

    private func cancelPolish() {
        polishTask?.cancel()
        polishTask = nil
        guard let id = recordingID else { return }
        recordingID = nil
        let polisher = polisher
        Task { await polisher.discardPrewarm(recordingID: id) }
    }

    /// Query at each attempt, including launch under already-elevated pressure.
    /// Unknown pressure skips speculative work. Demand loading is unaffected.
    static func memoryPressureIsNormal() -> Bool {
        var level: Int32 = 0
        var size = MemoryLayout.size(ofValue: level)
        return sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0) == 0
            && level == Int32(DispatchSource.MemoryPressureEvent.normal.rawValue)
    }
}
