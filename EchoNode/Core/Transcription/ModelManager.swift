import Dispatch
import FluidAudio
import Foundation
import Observation

/// Owns both transcription engines and their download lifecycle, so
/// `DictationCoordinator` and the Models settings tab share one source of
/// truth for "is this engine ready to transcribe".
///
/// Preparation, removal and unloading are mutually exclusive per engine: every
/// operation registers itself here before its first suspension point, and
/// every later operation re-checks that registration after waiting.
/// `ModelManager+Operations.swift` holds those operations.
@MainActor @Observable final class ModelManager {
    /// Engines whose last `prepare` failed while model files were on disk —
    /// the ones Settings offers "Remove Download" for in the `.failed` state.
    var failedWithFilesOnDisk: Set<TranscriptionEngineKind> = []

    var status: [TranscriptionEngineKind: ModelStatus] = [
        .parakeet: .notDownloaded,
        .parakeetUltra: .notDownloaded,
        .whisper: .notDownloaded,
        .nemotronStreaming: .notDownloaded,
        // Always ready from the start — no engine-wide download exists to
        // wait for; see AppleSpeechTranscriptionEngine's doc comment.
        .appleSpeech: .ready
    ]

    let preparationPolicy: ModelPreparation.Policy
    let settings: SettingsStore
    let engines: [TranscriptionEngineKind: any TranscriptionEngine]
    /// One load per engine with independently cancellable waiters. Once the
    /// last waiter withdraws, its generation is detached so a retry can start.
    var inFlightPrepares: [TranscriptionEngineKind: ModelPreparation] = [:]
    var inFlightRemovals: Set<TranscriptionEngineKind> = []
    /// `transcribe` calls currently running per engine; one of the things
    /// that keeps an engine from being unloaded or deleted.
    var transcriptionsInFlight: [TranscriptionEngineKind: Int] = [:]
    /// Unloads that have been decided but not finished. A `prepare` for the
    /// same engine waits for it, so a dictation that starts mid-unload
    /// reloads the model afterwards instead of finding it half released.
    /// Removal and another unload are refused while it is registered.
    var inFlightUnloads: [TranscriptionEngineKind: Task<Void, Never>] = [:]
    /// Abandoned preparation tasks that are still inside the SDK. The
    /// preparation entry is detached immediately so a new caller can retry,
    /// but the old load may still be writing model files: removal and unload
    /// stay refused until every such task has actually returned.
    var retiringPreparations: [TranscriptionEngineKind: [UUID: Task<Void, Never>]] = [:]
    /// Set by an engine switch or a memory-pressure event; consumed by the
    /// next sweep that finds the app idle.
    var unloadSweepPending = false
    var meetingReserved = false
    var observedEngine: TranscriptionEngineKind
    /// Whether the app is between dictations, command-mode runs and file
    /// transcriptions. Engines used by a live session (streaming engines are
    /// driven directly, not through `transcribe`) are only safe to unload
    /// while this holds. Reads observable state so views and `startMonitoring`
    /// re-evaluate when it flips.
    let isIdle: @MainActor () -> Bool
    /// Called after an engine's model has been released from memory, so
    /// caches built on top of it can drop their state.
    @ObservationIgnored var onEngineUnloaded: ((TranscriptionEngineKind) -> Void)?
    @ObservationIgnored var memoryPressureSource: (any DispatchSourceMemoryPressure)?

    #if DEBUG
        /// Test seam: called just before `prepare` suspends on an unload, so a
        /// test can act at exactly that point instead of sleeping.
        @ObservationIgnored var prepareWillWaitForUnloadForTesting: ((TranscriptionEngineKind) -> Void)?
    #endif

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

    /// Refuses removal/unloading while preparation, a retired preparation task,
    /// transcription, session cleanup or another unload owns this engine,
    /// including after the app returns to idle.
    func isInUse(_ kind: TranscriptionEngineKind) -> Bool {
        !isIdle() || !isAvailable(kind)
    }

    /// Whether nothing else owns `kind`, ignoring the app phase. Callers that
    /// may legitimately run while the app is busy (a meeting's release) check
    /// their own phase separately; everything else goes through `isInUse`.
    func isAvailable(_ kind: TranscriptionEngineKind) -> Bool {
        inFlightUnloads[kind] == nil && inFlightPrepares[kind] == nil && !inFlightRemovals.contains(kind)
            && (retiringPreparations[kind]?.isEmpty ?? true)
            && (transcriptionsInFlight[kind] ?? 0) == 0 && !hasActiveSession(kind)
    }

    func hasActiveSession(_ kind: TranscriptionEngineKind) -> Bool {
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
        guard !isIdle(), !meetingReserved, engines.keys.allSatisfy(isAvailable) else { return false }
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
        for (kind, engine) in engines where isAvailable(kind) {
            unloads.append(startUnload(kind, engine: engine))
        }
        for task in unloads {
            await task.value
        }
    }

    func endMeetingProcessing() {
        meetingReserved = false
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
