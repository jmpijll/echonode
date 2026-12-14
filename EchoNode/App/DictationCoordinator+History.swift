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
        let undo = readback.finish(capture, delivery: delivery, target: target, to: destination, entry: entry)
        return InsertionReport(flash: delivery.hudFlash, undo: undo, delivered: delivery.succeeded)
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
        return history.record(
            text: capture.transcript,
            rawText: capture.rawTranscript,
            targetAppBundleID: bundleID,
            duration: capture.duration,
            engine: capture.engine.rawValue,
            tokenTimings: capture.tokenTimings,
            audio: audio,
            recoveryID: recoveryID
        )
    }

    /// Transcribes a recording claimed via `RecordingRecovery` at launch
    /// and files it straight to History — never `insertAndRecord`,
    /// since there's no real "frontmost app" to target right after a fresh
    /// launch. Reuses `transcribeOutcome` as-is with no target app context,
    /// then surfaces `.recovered` (not `.transcribed`) via the normal menu
    /// bar status line rather than a launch-time dialog.
    ///
    /// Holds `.recoveringRecording` for the whole transcription so a hotkey
    /// press during it is refused instead of overlapping the same engine.
    /// The claimed spool file stays on disk and is only acknowledged once
    /// recovery reaches a durable terminal outcome (persisted to on-disk
    /// History, already present under `claimed.id`, or confirmed silence /
    /// empty transcript) — never on cancellation, transient transcription
    /// failure, volatile storage, or failed History save.
    func recoverPendingRecording(_ claimed: RecordingRecovery.ClaimedRecording) async {
        guard !Task.isCancelled, shouldTranscribeClaimedRecording(claimed) else { return }
        guard await appState.enterWhenIdle(.recoveringRecording) else { return }
        defer { appState.transition(to: .idle) }
        let (outcome, _) = await transcriber.transcribeOutcome(from: claimed.samples, to: .none)
        guard !Task.isCancelled else {
            Log.audio.info("Launch recovery was cancelled; keeping claimed recording for next launch")
            return
        }
        finishClaimedRecovery(claimed, outcome: outcome)
    }

    private func shouldTranscribeClaimedRecording(_ claimed: RecordingRecovery.ClaimedRecording) -> Bool {
        guard history.isPersistent else { return true }
        switch history.containsRecoveryEntry(id: claimed.id) {
        case true:
            Log.audio.info("Claimed recovery spool already saved to History; cleaning up leftover spool")
            claimed.acknowledge()
            return false
        case nil:
            Log.audio.warning("Could not verify whether claimed recording was already saved; keeping spool for retry")
            return false
        case false:
            return true
        }
    }

    private func finishClaimedRecovery(_ claimed: RecordingRecovery.ClaimedRecording, outcome: CaptureOutcome) {
        switch outcome {
        case let .transcribed(capture) where !capture.transcript.isEmpty:
            recordOnly(capture, targeting: nil, recoveryID: claimed.id)
            guard history.lastSaveSucceeded else {
                Log.audio.error("Recovered dictation could not be saved to History; keeping claimed recording for retry")
                return
            }
            if history.isPersistent {
                claimed.acknowledge()
            } else {
                Log.audio.warning(
                    "Recovered dictation saved to volatile storage only; keeping claimed recording for next persistent launch"
                )
            }
            setOutcome(.recovered(capture))
        case .silence, .transcribed:
            claimed.acknowledge()
        case let .failed(message):
            Log.audio.warning("Launch recovery failed (\(message, privacy: .public)); keeping claimed recording for retry")
        case .recovered, .disabled, .modelPreparing, .captureReserved:
            Log.audio.warning("Launch recovery did not finish durably; keeping claimed recording for retry")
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
