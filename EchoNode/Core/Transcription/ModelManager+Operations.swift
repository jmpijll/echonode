import Foundation

// MARK: - Removing a download

extension ModelManager {
    /// Deletes a downloaded model's files ("Remove Download", Settings →
    /// Speech Engine) and resets its status back to "not downloaded".
    /// Refuses while a download, unload, transcription or live session owns
    /// the engine. Whichever way the deletion ends, `status` is reconciled
    /// with what is actually still on disk, so Settings always offers the
    /// action that matches reality.
    @discardableResult
    func removeDownload(_ kind: TranscriptionEngineKind) async -> Bool {
        guard let engine = engines[kind] else { return false }
        guard isIdle(), isAvailable(kind) else { return false }
        // Covers both the visible downloading state and the brief window
        // where a prepare is in flight but hasn't set `.downloading` yet.
        if case .downloading = status[kind] ?? .notDownloaded {
            return false
        }
        inFlightRemovals.insert(kind)
        defer {
            inFlightRemovals.remove(kind)
            retryDeferredUnloads()
        }
        do {
            let knownDirectory = settings.modelDirectory(for: kind)
            try await engine.removeDownload(knownDirectory: knownDirectory)
            // An engine that silently left files behind must not be reported
            // as removed: the next launch would show a download that isn't
            // there, or hide one that still is.
            guard await !(engine.hasModelFilesOnDisk(knownDirectory: knownDirectory)) else {
                failedWithFilesOnDisk.insert(kind)
                // Files are still on disk, so a restart must keep offering
                // "Remove Download" rather than pretending nothing is there.
                settings.setModelReady(true, for: kind)
                status[kind] = .failed(Self.removalFailureMessage)
                return false
            }
            status[kind] = .notDownloaded
            failedWithFilesOnDisk.remove(kind)
            settings.setModelReady(false, for: kind)
            settings.setModelDirectory(nil, for: kind)
            return true
        } catch {
            Log.asr.error(
                "Failed to remove \(kind.rawValue, privacy: .public) model files: \(error.localizedDescription, privacy: .public)"
            )
            let hasFiles = await engine.hasModelFilesOnDisk(knownDirectory: settings.modelDirectory(for: kind))
            if hasFiles {
                // Keep the persisted "downloaded" state: files are still there,
                // even if the deletion failed partway through, so a restart
                // must still offer removal.
                failedWithFilesOnDisk.insert(kind)
                settings.setModelReady(true, for: kind)
                status[kind] = .failed(Self.removalFailureMessage)
            } else {
                failedWithFilesOnDisk.remove(kind)
                status[kind] = .notDownloaded
                settings.setModelReady(false, for: kind)
                settings.setModelDirectory(nil, for: kind)
            }
            return false
        }
    }

    private static var removalFailureMessage: String {
        String(localized: "Couldn't remove the downloaded files. Try again, or delete them manually from Finder.")
    }
}

// MARK: - Unloading inactive engines

extension ModelManager {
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
    func retryDeferredUnloads() {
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
            guard isAvailable(kind) else {
                unloadSweepPending = true
                continue
            }
            unloads.append(startUnload(kind, engine: engine))
        }
        for task in unloads {
            await task.value
        }
    }

    /// Registers an unload before it can suspend. The task cannot start until
    /// this synchronous pass yields, so the registration is always in place
    /// when any other operation next looks.
    @discardableResult
    func startUnload(_ kind: TranscriptionEngineKind, engine: any TranscriptionEngine) -> Task<Void, Never> {
        if let existing = inFlightUnloads[kind] {
            Log.asr.error("Unload already registered for \(kind.rawValue, privacy: .public); reusing in-flight task")
            return existing
        }
        let task = Task { await unload(kind, engine: engine) }
        inFlightUnloads[kind] = task
        return task
    }

    private func unload(_ kind: TranscriptionEngineKind, engine: any TranscriptionEngine) async {
        defer { inFlightUnloads[kind] = nil }
        guard await engine.isReady else { return }
        Log.asr.info("Unloading idle engine \(kind.rawValue, privacy: .public)")
        await engine.unload()
        onEngineUnloaded?(kind)
    }
}

// MARK: - Preparing an engine

extension ModelManager {
    /// Callers share one load, but each owns a cancellable waiter. The last
    /// withdrawal detaches the generation immediately, even if the SDK never
    /// returns; a later prepare can retry and old progress/results are ignored.
    ///
    /// An unload already in flight is awaited first, and the admission checks
    /// run again afterwards: the wait can be cancelled, a meeting can start, or
    /// a removal can begin in the meantime, and none of those may be overtaken
    /// by a load.
    @discardableResult
    func prepare(_ kind: TranscriptionEngineKind, forMeeting: Bool = false) async -> Bool {
        while let unloading = inFlightUnloads[kind] {
            guard canPrepare(kind, forMeeting: forMeeting) else { return false }
            #if DEBUG
                prepareWillWaitForUnloadForTesting?(kind)
            #endif
            await unloading.value
        }
        guard canPrepare(kind, forMeeting: forMeeting) else { return false }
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

    /// Deliberately independent of `isAvailable`: preparing is allowed while
    /// the app is busy and while another prepare is already in flight (those
    /// join it). It refuses only what genuinely conflicts.
    private func canPrepare(_ kind: TranscriptionEngineKind, forMeeting: Bool) -> Bool {
        !Task.isCancelled && (!meetingReserved || forMeeting) && !inFlightRemovals.contains(kind)
    }

    func abandonPreparation(_ kind: TranscriptionEngineKind) {
        guard let preparation = inFlightPrepares.removeValue(forKey: kind) else { return }
        if let task = preparation.task {
            retiringPreparations[kind, default: [:]][preparation.id] = task
        }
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
        if let preparation = inFlightPrepares[kind], preparation.id == id {
            inFlightPrepares[kind] = nil
            preparation.finish(result)
        } else {
            unloadSweepPending = true
        }
        // The task is now out of the SDK, so removal and unload may proceed.
        if retiringPreparations[kind]?.removeValue(forKey: id) != nil,
           retiringPreparations[kind]?.isEmpty == true {
            retiringPreparations[kind] = nil
        }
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
        let hadModelOnDisk = await engine.hasModelFilesOnDisk(knownDirectory: settings.modelDirectory(for: kind))
        guard isCurrentPreparation(kind, id: id) else { return false }
        do {
            try await engine.prepare { [weak self] progress in
                Task { @MainActor [weak self] in
                    guard let self, inFlightPrepares[kind]?.id == id, case let .downloading(current) = status[kind] else { return }
                    status[kind] = .downloading(progress: max(current, progress))
                    inFlightPrepares[kind]?.armDeadline()
                }
            }
            guard isCurrentPreparation(kind, id: id) else { return false }
            return await markPrepared(kind, id: id, engine: engine)
        } catch {
            guard isCurrentPreparation(kind, id: id) else { return false }
            let hasFiles = await engine.hasModelFilesOnDisk(knownDirectory: settings.modelDirectory(for: kind))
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
