import AppKit
import ApplicationServices

/// `DictationCoordinator`'s History-recording paths — split into an
/// extension purely to keep the main file under the file-length ceiling
/// (M25 already established this file needs periodic extraction as
/// features add to it; see `transcriber`'s own doc comment).
extension DictationCoordinator {
    /// Inserts the transcript into the frontmost app and records a history
    /// entry. Insertion failure is logged, not fatal — the text still lands
    /// in history so it isn't lost, and the user can copy it from there.
    /// Returns what the HUD should flash about the insertion, if anything.
    func insertAndRecord(
        _ capture: CapturedDictation, targeting bundleID: String?, element: AXUIElement?,
        ownApp: OwnAppDestination?
    ) async -> HUDFlash? {
        let delivery = await insertion.deliver(
            capture.transcript, pressReturn: capture.shouldPressEnter, targeting: bundleID, element: element,
            ownApp: ownApp
        )
        if !delivery.succeeded {
            Log.insertion.warning("Could not insert dictated text into the focused app")
        }
        recordOnly(capture, targeting: bundleID)
        return delivery.hudFlash
    }

    /// Files a capture to History without inserting anywhere — shared by
    /// `insertAndRecord` (after a real insertion attempt) and the M49
    /// review gate's Discard path (no insertion attempted at all).
    func recordOnly(_ capture: CapturedDictation, targeting bundleID: String?) {
        guard !capture.transcript.isEmpty else { return }
        history.record(
            text: capture.transcript,
            rawText: capture.rawTranscript,
            targetAppBundleID: bundleID,
            duration: capture.duration,
            engine: capture.engine.rawValue,
            tokenTimings: capture.tokenTimings
        )
    }

    /// Transcribes a recording recovered via `RecordingRecovery` at launch
    /// (M15) and files it straight to History — never `insertAndRecord`,
    /// since there's no real "frontmost app" to target right after a fresh
    /// launch. Reuses `transcribeOutcome` as-is with no target app context,
    /// then surfaces `.recovered` (not `.transcribed`) via the normal menu
    /// bar status line rather than a launch-time dialog.
    ///
    /// Holds `.recoveringRecording` for the whole transcription so a hotkey
    /// press during it is refused instead of overlapping the same engine.
    /// The hotkeys are already live by the time this runs, so if something
    /// else is mid-cycle the samples wait for `.idle` rather than being lost.
    func recoverPendingRecording(_ samples: [Float]) async {
        guard await appState.enterWhenIdle(.recoveringRecording) else { return }
        defer { appState.transition(to: .idle) }
        let (outcome, _) = await transcriber.transcribeOutcome(from: samples, bundleID: nil, url: nil)
        guard case let .transcribed(capture) = outcome, !capture.transcript.isEmpty else { return }
        recordOnly(capture, targeting: nil)
        setOutcome(.recovered(capture))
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
