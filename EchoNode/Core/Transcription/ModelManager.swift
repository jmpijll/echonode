import Dispatch
import FluidAudio
import Foundation
import Observation

/// Owns both transcription engines and their download lifecycle, so
/// `DictationCoordinator` and the Models settings tab share one source of
/// truth for "is this engine ready to transcribe".
@MainActor @Observable final class ModelManager {
    /// Engines whose last `prepare` failed while model files were on disk —
    /// the ones Settings offers "Remove Download" for in the `.failed` state.
    private var failedWithFilesOnDisk: Set<TranscriptionEngineKind> = []

    private(set) var status: [TranscriptionEngineKind: ModelStatus] = [
        .parakeet: .notDownloaded,
        .parakeetUltra: .notDownloaded,
        .whisper: .notDownloaded,
        .nemotronStreaming: .notDownloaded,
        // Always ready from the start — no engine-wide download exists to
        // wait for; see AppleSpeechTranscriptionEngine's doc comment.
        .appleSpeech: .ready
    ]

    private let preparationPolicy: ModelPreparation.Policy
    private let settings: SettingsStore
    private let engines: [TranscriptionEngineKind: any TranscriptionEngine]
    /// One load per engine with independently cancellable waiters. Once the
    /// last waiter withdraws, its generation is detached so a retry can start.
    private var inFlightPrepares: [TranscriptionEngineKind: ModelPreparation] = [:]
    private var inFlightRemovals: Set<TranscriptionEngineKind> = []
    /// `transcribe` calls currently running per engine; one of the things
    /// that keeps an engine from being unloaded or deleted.
    private var transcriptionsInFlight: [TranscriptionEngineKind: Int] = [:]
    /// Unloads that have been decided but not finished. A `prepare` for the
    /// same engine waits for it, so a dictation that starts mid-unload
    /// reloads the model afterwards instead of finding it half released.
    private var inFlightUnloads: [TranscriptionEngineKind: Task<Void, Never>] = [:]
    /// Set by an engine switch or a memory-pressure event; consumed by the
    /// next sweep that finds the app idle.
    private var unloadSweepPending = false
    private var meetingReserved = false
    private var observedEngine: TranscriptionEngineKind
    /// Whether the app is between dictations, command-mode runs and file
    /// transcriptions. Engines used by a live session (streaming engines are
    /// driven directly, not through `transcribe`) are only safe to unload
    /// while this holds. Reads observable state so views and `startMonitoring`
    /// re-evaluate when it flips.
    private let isIdle: @MainActor () -> Bool
    /// Called after an engine's model has been released from memory, so
    /// caches built on top of it can drop their state.
    @ObservationIgnored var onEngineUnloaded: ((TranscriptionEngineKind) -> Void)?
    @ObservationIgnored private(set) var memoryPressureSource: (any DispatchSourceMemoryPressure)?

    init(
        settings: SettingsStore,
        parakeet: any TranscriptionEngine,
        parakeetUltra: any TranscriptionEngine,
        whisper: any TranscriptionEngine,
        nemotronStreaming: any TranscriptionEngine,
        appleSpeech: any TranscriptionEngine,
        isIdle: @escaping @MainActor () -> Bool = { true }, preparationPolicy: ModelPreparation.Policy = .init()
    ) {
        self.preparationPolicy = preparationPolicy
        self.settings = settings
        self.isIdle = isIdle
        observedEngine = settings.transcriptionEngine
        // `.appleSpeech` maps to the *batch* engine here (file transcription
        // and any batch path); its live-dictation streaming is served by a
        // separate instance in `StreamingDictationController`.
        engines = [
            .parakeet: parakeet, .parakeetUltra: parakeetUltra, .whisper: whisper,
            .nemotronStreaming: nemotronStreaming, .appleSpeech: appleSpeech
        ]
        for engine in engines.values.compactMap({ $0 as? any StreamingTranscriptionEngine }) {
            EngineSessionGate.shared(for: engine).onIdle = { [weak self] in self?.retryDeferredUnloads() }
        }
        for kind in TranscriptionEngineKind.allCases where settings.isModelReady(for: kind) {
            status[kind] = .ready
        }
    }

    /// Refuses removal/unloading while preparation, transcription or session
    /// cleanup owns this engine, including after the app returns to idle.
    func isInUse(_ kind: TranscriptionEngineKind) -> Bool {
        !isIdle() || hasActiveSession(kind) || (transcriptionsInFlight[kind] ?? 0) > 0
            || inFlightPrepares[kind] != nil || inFlightRemovals.contains(kind)
    }

    private func hasActiveSession(_ kind: TranscriptionEngineKind) -> Bool {
        (engines[kind] as? any StreamingTranscriptionEngine).map { EngineSessionGate.shared(for: $0).isInUse } ?? false
    }

    /// Whether Settings shows "Remove Download" for `kind`: a ready model, or
    /// a failed one that left files behind (a damaged download the user has to
    /// clear before downloading again).
    func offersRemoveDownload(_ kind: TranscriptionEngineKind) -> Bool {
        switch status[kind] ?? .notDownloaded {
        case .ready: true
        case .failed: failedWithFilesOnDisk.contains(kind)
        case .notDownloaded, .downloading: false
        }
    }

    /// Deletes a downloaded model's files ("Remove Download", Settings →
    /// Transcription) and resets its status back to "not downloaded".
    /// Refuses while a download is actively in progress — removing files
    /// mid-download would just race the download's own writes — and while
    /// the engine is in use (`isInUse`).
    @discardableResult
    func removeDownload(_ kind: TranscriptionEngineKind) async -> Bool {
        guard let engine = engines[kind] else { return false }
        guard !isInUse(kind) else { return false }
        // Covers both the visible downloading state and the brief window
        // where a prepare is in flight but hasn't set `.downloading` yet.
        if case .downloading = status[kind] ?? .notDownloaded {
            return false
        }
        guard inFlightPrepares[kind] == nil else { return false }
        inFlightRemovals.insert(kind)
        defer {
            inFlightRemovals.remove(kind)
            retryDeferredUnloads()
        }
        do {
            try await engine.removeDownload(knownDirectory: settings.modelDirectory(for: kind))
            status[kind] = .notDownloaded
            failedWithFilesOnDisk.remove(kind)
            settings.setModelReady(false, for: kind)
            settings.setModelDirectory(nil, for: kind)
            return true
        } catch {
            Log.asr.error(
                "Failed to remove \(kind.rawValue, privacy: .public) model files: \(error.localizedDescription, privacy: .public)"
            )
            status[kind] = .failed(
                String(localized: "Couldn't remove the downloaded files. Try again, or delete them manually from Finder.")
            )
            return false
        }
    }

    /// Prepares `kind` if needed, then transcribes. Throws `TranscriptionError.notReady`
    /// only if preparation itself fails after this call already reported it via `status`.
    /// How each engine uses `terms` and `includeWordConfidence` differs — see
    /// `TranscriptionEngine.transcribe`'s doc comment.
    func transcribe(
        _ samples: [Float], language: DictationLanguage, using kind: TranscriptionEngineKind,
        terms: [VocabularyBoostTerm] = [], includeWordConfidence: Bool = false, forMeeting: Bool = false
    ) async throws -> Transcript {
        transcriptionsInFlight[kind, default: 0] += 1
        defer {
            transcriptionsInFlight[kind, default: 0] -= 1
            retryDeferredUnloads()
        }
        guard await prepare(kind, forMeeting: forMeeting), let engine = engines[kind] else { throw TranscriptionError.notReady }
        if let streaming = engine as? any StreamingTranscriptionEngine {
            let gate = EngineSessionGate.shared(for: streaming)
            let lease = try await gate.acquire()
            defer { gate.release(lease) }
            try Task.checkCancellation()
            return try await engine.transcribe(samples, language: language, terms: terms, includeWordConfidence: includeWordConfidence)
        }
        try Task.checkCancellation()
        return try await engine.transcribe(samples, language: language, terms: terms, includeWordConfidence: includeWordConfidence)
    }

    /// Reserves model preparation while a file-processing phase owns the app.
    func beginMeetingProcessing() -> Bool {
        guard !isIdle(), !meetingReserved, inFlightPrepares.isEmpty, inFlightUnloads.isEmpty, inFlightRemovals.isEmpty,
              transcriptionsInFlight.values.allSatisfy({ $0 == 0 }),
              !engines.keys.contains(where: hasActiveSession) else { return false }
        meetingReserved = true
        return true
    }

    func cancelMeetingPreparation() {
        guard meetingReserved else { return }
        for kind in Array(inFlightPrepares.keys) {
            abandonPreparation(kind)
        }
    }

    /// Called only while the meeting owns the app phase. Files remain on disk.
    func releaseMeetingModels() async {
        guard meetingReserved else { return }
        var unloads: [Task<Void, Never>] = []
        for (kind, engine) in engines {
            guard inFlightUnloads[kind] == nil, inFlightPrepares[kind] == nil,
                  (transcriptionsInFlight[kind] ?? 0) == 0, !hasActiveSession(kind) else { continue }
            let task = Task { await unload(kind, engine: engine) }
            inFlightUnloads[kind] = task
            unloads.append(task)
        }
        for task in unloads {
            await task.value
        }
    }

    func endMeetingProcessing() {
        meetingReserved = false
    }

    // MARK: - Unloading inactive engines

    /// Starts the two triggers that release memory held by engines other than
    /// the selected one: the user switching engines, and the system reporting
    /// memory pressure. Both only ever *request* an unload; it runs once the
    /// app is idle (`requestInactiveEngineUnload`).
    func startMonitoring() {
        guard memoryPressureSource == nil else { return }
        observeEngineAndIdleState()
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        source.setEventHandler { [weak self] in
            Task { @MainActor [weak self] in
                await self?.requestInactiveEngineUnload()
            }
        }
        source.resume()
        memoryPressureSource = source
    }

    private func observeEngineAndIdleState() {
        withObservationTracking {
            _ = settings.transcriptionEngine
            _ = isIdle()
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                observeEngineAndIdleState()
                if settings.transcriptionEngine != observedEngine {
                    observedEngine = settings.transcriptionEngine
                    unloadSweepPending = true
                }
                await runPendingUnloadSweep()
            }
        }
    }

    /// Asks for every engine except the selected one to be unloaded. Runs now
    /// if the app is idle, otherwise at the next idle moment; the downloaded
    /// files stay and the next use reloads the model through `prepare`.
    func requestInactiveEngineUnload() async {
        unloadSweepPending = true
        await runPendingUnloadSweep()
    }

    /// An engine skipped because it was mid-`prepare` or mid-`transcribe` keeps
    /// the sweep pending; this runs it again once that work has finished.
    private func retryDeferredUnloads() {
        guard unloadSweepPending else { return }
        Task { await runPendingUnloadSweep() }
    }

    private func runPendingUnloadSweep() async {
        guard unloadSweepPending, isIdle() else { return }
        unloadSweepPending = false
        // Every unload is registered in this one synchronous pass, so a
        // dictation starting during the awaits below sees them and waits in
        // `prepare` rather than racing the release.
        var unloads: [Task<Void, Never>] = []
        for kind in TranscriptionEngineKind.allCases
            where kind != settings.transcriptionEngine && !kind.supports(.noDownload) {
            guard let engine = engines[kind], inFlightUnloads[kind] == nil else { continue }
            guard !isInUse(kind) else {
                unloadSweepPending = true
                continue
            }
            let task = Task { await unload(kind, engine: engine) }
            inFlightUnloads[kind] = task
            unloads.append(task)
        }
        for task in unloads {
            await task.value
        }
    }

    private func unload(_ kind: TranscriptionEngineKind, engine: any TranscriptionEngine) async {
        defer { inFlightUnloads[kind] = nil }
        guard await engine.isReady else { return }
        Log.asr.info("Unloading idle engine \(kind.rawValue, privacy: .public)")
        await engine.unload()
        onEngineUnloaded?(kind)
    }
}

#if DEBUG
    extension ModelManager {
        /// Lets the screenshot run show a download state without downloading anything.
        func setStatusForScreenshot(_ status: ModelStatus, for kind: TranscriptionEngineKind) {
            self.status[kind] = status
        }
    }
#endif

extension ModelManager {
    /// Callers share one load, but each owns a cancellable waiter. The last
    /// withdrawal detaches the generation immediately, even if the SDK never
    /// returns; a later prepare can retry and old progress/results are ignored.
    @discardableResult
    func prepare(_ kind: TranscriptionEngineKind, forMeeting: Bool = false) async -> Bool {
        guard !Task.isCancelled, !meetingReserved || forMeeting, !inFlightRemovals.contains(kind) else { return false }
        if let unloading = inFlightUnloads[kind] {
            await unloading.value
        }
        let preparation: ModelPreparation
        if let existing = inFlightPrepares[kind] {
            preparation = existing
        } else {
            preparation = ModelPreparation(
                previousStatus: status[kind] ?? .notDownloaded,
                previouslyFailedWithFiles: failedWithFilesOnDisk.contains(kind), policy: preparationPolicy
            )
            let id = preparation.id
            preparation.onAbandoned = { [weak self] in
                guard self?.inFlightPrepares[kind]?.id == id else { return }
                self?.abandonPreparation(kind)
            }
            inFlightPrepares[kind] = preparation
            preparation.armDeadline()
            preparation.task = Task {
                let result = await runPrepare(kind, id: id)
                completePreparation(kind, id: id, result: result)
            }
        }
        return await preparation.wait()
    }

    private func abandonPreparation(_ kind: TranscriptionEngineKind) {
        guard let preparation = inFlightPrepares.removeValue(forKey: kind) else { return }
        preparation.cancel()
        status[kind] = preparation.previousStatus
        if preparation.previouslyFailedWithFiles {
            failedWithFilesOnDisk.insert(kind)
        } else {
            failedWithFilesOnDisk.remove(kind)
        }
        retryDeferredUnloads()
    }

    private func completePreparation(_ kind: TranscriptionEngineKind, id: UUID, result: Bool) {
        guard let preparation = inFlightPrepares[kind], preparation.id == id else {
            unloadSweepPending = true
            retryDeferredUnloads()
            return
        }
        inFlightPrepares[kind] = nil
        preparation.finish(result)
        retryDeferredUnloads()
    }

    private func isCurrentPreparation(_ kind: TranscriptionEngineKind, id: UUID) -> Bool {
        !Task.isCancelled && inFlightPrepares[kind]?.id == id
    }

    private func runPrepare(_ kind: TranscriptionEngineKind, id: UUID) async -> Bool {
        guard let engine = engines[kind] else { return false }
        let ready = await engine.isReady
        guard isCurrentPreparation(kind, id: id) else { return false }
        if ready {
            return await markPrepared(kind, id: id, engine: engine)
        }
        status[kind] = .downloading(progress: 0)
        failedWithFilesOnDisk.remove(kind)
        let hadModelOnDisk = await engine.hasModelFilesOnDisk
        guard isCurrentPreparation(kind, id: id) else { return false }
        do {
            try await engine.prepare { [weak self] progress in
                Task { @MainActor [weak self] in
                    guard let self, inFlightPrepares[kind]?.id == id, case .downloading = status[kind] else { return }
                    status[kind] = .downloading(progress: progress)
                    inFlightPrepares[kind]?.armDeadline()
                }
            }
            guard isCurrentPreparation(kind, id: id) else { return false }
            return await markPrepared(kind, id: id, engine: engine)
        } catch {
            guard isCurrentPreparation(kind, id: id) else { return false }
            let hasFiles = await engine.hasModelFilesOnDisk
            guard isCurrentPreparation(kind, id: id) else { return false }
            Log.asr.error("Failed to prepare \(kind.rawValue, privacy: .public): \(error.localizedDescription, privacy: .public)")
            status[kind] = .failed(PrepareFailure(error: error, hadModelOnDisk: hadModelOnDisk).message)
            if hasFiles {
                failedWithFilesOnDisk.insert(kind)
            }
            return false
        }
    }

    private func markPrepared(_ kind: TranscriptionEngineKind, id: UUID, engine: any TranscriptionEngine) async -> Bool {
        let directory = await engine.modelDirectory
        guard isCurrentPreparation(kind, id: id) else { return false }
        status[kind] = .ready
        settings.setModelReady(true, for: kind)
        if let directory {
            settings.setModelDirectory(directory, for: kind)
        }
        return true
    }
}
