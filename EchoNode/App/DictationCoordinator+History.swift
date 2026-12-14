import AppKit
import ApplicationServices

/// What `insertAndRecord` leaves for the HUD: a notice about the insertion,
/// an undo offer when the cleanup can be taken back, and whether the text
/// actually reached its target.
struct InsertionReport {
    let flash: HUDFlash?
    let undo: PendingCleanupUndo?
    let delivered: Bool
}

/// Where one dictation's text is headed, decided when the recording ended and
/// carried through insertion unchanged.
struct InsertionDestination {
    let bundleID: String?
    /// The browser tab's address when the app has site rules; see `AppOverrideStore.resolutionURL`.
    let url: String?
    let element: AXUIElement?
    let ownApp: OwnAppDestination?

    /// No destination at all: a recording recovered at launch has no app or field.
    static let none = InsertionDestination(bundleID: nil, url: nil, element: nil, ownApp: nil)
}

/// `DictationCoordinator`'s History-recording paths.
extension DictationCoordinator {
    /// Inserts the transcript into the frontmost app and records a history
    /// entry. Insertion failure is logged, not fatal — the text still lands
    /// in history so it isn't lost, and the user can copy it from there.
    /// Returns what the HUD should flash about the insertion, if anything, and
    /// the "Undo cleanup" offer when the inserted text can be taken back.
    /// `audio` is kept with the entry when "Keep recordings" is on.
    func insertAndRecord(_ capture: CapturedDictation, to destination: InsertionDestination, audio: [Float]) async -> InsertionReport {
        let bundleID = destination.bundleID
        #if DEBUG
            let readbackInterval = LatencySignposts.begin(.readback)
        #endif
        let target = readback.target(for: capture, to: destination)
        #if DEBUG
            LatencySignposts.end(.readback, readbackInterval)
            let insertionInterval = LatencySignposts.begin(.insertion)
        #endif
        let delivery = await insertion.deliver(
            capture.transcript, pressReturn: capture.shouldPressEnter, targeting: bundleID, element: destination.element,
            ownApp: destination.ownApp
        )
        #if DEBUG
            LatencySignposts.end(.insertion, insertionInterval)
            if delivery.succeeded {
                LatencySignposts.inserted()
            }
        #endif
        if !delivery.succeeded {
            Log.insertion.warning("Could not insert dictated text into the focused app")
        }
        #if DEBUG
            let postInterval = LatencySignposts.begin(.postInsertion)
            defer { LatencySignposts.end(.postInsertion, postInterval) }
        #endif
        let entry = recordOnly(capture, targeting: bundleID, audio: audio)
        let historySaved = capture.transcript.isEmpty || history.lastSaveSucceeded
        let flash: HUDFlash? = if !historySaved {
            delivery == .failed ? .insertionAndHistorySaveFailed : .historySaveFailed
        } else {
            delivery.hudFlash
        }
        let undo = readback.finish(capture, delivery: delivery, target: target, to: destination, entry: entry)
        return InsertionReport(flash: flash, undo: undo, delivered: delivery.succeeded)
    }

    /// Files a capture to History without inserting anywhere — shared by
    /// `insertAndRecord` (after a real insertion attempt) and the
    /// low-confidence review gate's Discard path (no insertion attempted at all).
    /// Only a dictation that was actually delivered passes `audio`: a discarded
    /// one (a voice that didn't match, a rejected review) keeps its text but
    /// not its sound, and neither does a recovered or cancelled recording.
    @discardableResult
    func recordOnly(
        _ capture: CapturedDictation, targeting bundleID: String?, audio: [Float]? = nil, recoveryID: String? = nil
    ) -> DictationHistoryEntry? {
        guard !capture.transcript.isEmpty else { return nil }
        let entry = history.record(
            text: capture.transcript,
            rawText: capture.rawTranscript,
            targetAppBundleID: bundleID,
            duration: capture.duration,
            engine: capture.engine.rawValue,
            tokenTimings: capture.tokenTimings,
            audio: audio,
            recoveryID: recoveryID
        )
        return history.lastSaveSucceeded ? entry : nil
    }

    /// Phase 2 of launch recovery: checks whether `reference` still needs
    /// transcription, loads its PCM samples lazily off the main actor, logs any
    /// claim diagnostic, and transcribes it into History.
    ///
    /// Reading one spool at a time off `@MainActor` keeps launch responsive and
    /// avoids holding multiple multi-megabyte PCM buffers in memory at once.
    func recoverPendingSpool(_ reference: RecordingRecovery.ClaimedSpoolReference) async {
        guard !Task.isCancelled, shouldTranscribeClaimedSpool(reference) else { return }
        let recovery = audio.recovery
        let claimResult = await Task.detached(priority: .utility) {
            recovery.readClaimedSpool(reference)
        }.value
        guard !Task.isCancelled else { return }

        switch claimResult {
        case .none:
            Log.audio.info("Claimed recovery spool \(reference.id, privacy: .public) was already absent before reading")
        case let .tooShort(sampleCount):
            Log.audio.info(
                "Skipped short recovery spool \(reference.id, privacy: .public) (\(sampleCount, privacy: .public) samples)"
            )
        case let .truncated(byteCount):
            Log.audio.error(
                "Launch recovery discarded truncated spool \(reference.id, privacy: .public) (\(byteCount, privacy: .public) bytes)"
            )
            setOutcome(.recoveryFailed)
        case let .oversized(byteCount, maxBytes):
            let id = reference.id
            Log.audio.error(
                "Discarded oversized spool \(id, privacy: .public) (\(byteCount, privacy: .public)/\(maxBytes, privacy: .public))"
            )
            setOutcome(.recoveryFailed)
        case let .unreadable(reason):
            if FileManager.default.fileExists(atPath: reference.url.path) {
                Log.audio.warning(
                    "Launch recovery could not read spool \(reference.id, privacy: .public) (\(reason, privacy: .public)); keeping for retry"
                )
            } else {
                Log.audio.error(
                    "Launch recovery quarantined unreadable spool \(reference.id, privacy: .public): \(reason, privacy: .public)"
                )
            }
            setOutcome(.recoveryFailed)
        case let .claimed(claimed):
            await transcribeClaimedRecording(claimed, reference: reference)
        }
    }

    /// Removes claimed spools retained only because History was running on
    /// volatile in-memory storage, when the user chooses to discard them.
    func discardPendingVolatileRecoveries() {
        var remaining: [RecordingRecovery.ClaimedSpoolReference] = []
        for reference in pendingVolatileRecoveries where !audio.recovery.acknowledgeClaimedRecording(at: reference.url) {
            remaining.append(reference)
        }
        pendingVolatileRecoveries = remaining
    }

    #if DEBUG
        /// Test convenience for exercising transcription on an already-loaded
        /// `ClaimedRecording`.
        func recoverPendingRecording(_ claimed: RecordingRecovery.ClaimedRecording) async {
            let reference = RecordingRecovery.ClaimedSpoolReference(id: claimed.id, url: claimed.url)
            guard !Task.isCancelled, shouldTranscribeClaimedSpool(reference) else { return }
            await transcribeClaimedRecording(claimed, reference: reference)
        }
    #endif

    private func transcribeClaimedRecording(
        _ claimed: RecordingRecovery.ClaimedRecording, reference: RecordingRecovery.ClaimedSpoolReference
    ) async {
        guard !Task.isCancelled else { return }
        guard await appState.enterWhenIdle(.recoveringRecording) else { return }
        defer { appState.transition(to: .idle) }
        let (outcome, _) = await transcriber.transcribeOutcome(from: claimed.samples, to: .none)
        guard !Task.isCancelled else {
            Log.audio.info("Launch recovery was cancelled; keeping claimed recording for next launch")
            return
        }
        finishClaimedRecovery(claimed, reference: reference, outcome: outcome)
    }

    private func shouldTranscribeClaimedSpool(_ reference: RecordingRecovery.ClaimedSpoolReference) -> Bool {
        if history.isPersistent {
            switch history.containsRecoveryEntry(id: reference.id) {
            case true:
                Log.audio.info("Claimed recovery spool already saved to History; cleaning up leftover spool")
                audio.recovery.acknowledgeClaimedRecording(at: reference.url)
                pendingVolatileRecoveries.removeAll { $0 == reference }
                return false
            case nil:
                Log.audio.warning("Could not verify whether claimed recording was already saved; keeping spool for retry")
                return false
            case false:
                return true
            }
        }
        if audio.recovery.isVolatileRecoveryAnnounced(for: reference) {
            trackVolatileRecovery(reference)
            let id = reference.id
            Log.audio.info(
                "Skipping repeat volatile launch recovery for \(id, privacy: .public) until persistent storage returns or user discards it"
            )
            return false
        }
        return true
    }

    private func finishClaimedRecovery(
        _ claimed: RecordingRecovery.ClaimedRecording, reference: RecordingRecovery.ClaimedSpoolReference, outcome: CaptureOutcome
    ) {
        switch outcome {
        case let .transcribed(capture) where !capture.transcript.isEmpty:
            recordOnly(capture, targeting: nil, recoveryID: claimed.id)
            guard history.lastSaveSucceeded else {
                Log.audio.error("Recovered dictation could not be saved to History; keeping claimed recording for retry")
                hud.flash(.historySaveFailed)
                return
            }
            if history.isPersistent {
                claimed.acknowledge()
                pendingVolatileRecoveries.removeAll { $0 == reference }
            } else {
                audio.recovery.markVolatileRecoveryAnnounced(for: reference)
                trackVolatileRecovery(reference)
                Log.audio.warning(
                    "Recovered dictation saved to volatile storage only; keeping claimed recording for next persistent launch"
                )
            }
            setOutcome(.recovered(capture))
        case .silence, .transcribed:
            claimed.acknowledge()
            pendingVolatileRecoveries.removeAll { $0 == reference }
        case let .failed(message):
            recordRecoveryFailure(reference: reference, reason: message)
        case .recovered, .recoveryFailed, .disabled, .modelPreparing, .captureReserved:
            Log.audio.warning("Launch recovery did not finish durably; keeping claimed recording for retry")
        }
    }

    private func recordRecoveryFailure(reference: RecordingRecovery.ClaimedSpoolReference, reason: String) {
        let attempts = audio.recovery.recordFailure(for: reference)
        let id = reference.id
        let maxAttempts = RecordingRecovery.maxRetryAttempts
        if attempts >= maxAttempts {
            audio.recovery.quarantineClaimedRecording(at: reference.url, reason: reason)
            pendingVolatileRecoveries.removeAll { $0 == reference }
            Log.audio.error(
                "Quarantined \(id, privacy: .public) after \(attempts, privacy: .public) recovery failures: \(reason, privacy: .public)"
            )
            setOutcome(.recoveryFailed)
        } else {
            Log.audio.warning(
                "Recovery attempt \(attempts, privacy: .public)/\(maxAttempts, privacy: .public) failed: \(reason, privacy: .public)"
            )
        }
    }

    private func trackVolatileRecovery(_ reference: RecordingRecovery.ClaimedSpoolReference) {
        if !pendingVolatileRecoveries.contains(reference) {
            pendingVolatileRecoveries.append(reference)
        }
    }

    /// Called when a start is refused because the phase isn't `.idle`: says
    /// so in the menu bar status if voice enrollment or launch recovery is
    /// the reason (a busy dictation or transform already shows its own phase).
    func surfaceReservedStart() {
        if let outcome = CaptureOutcome.refusedStart(during: appState.phase) {
            setOutcome(outcome)
        }
    }
}
