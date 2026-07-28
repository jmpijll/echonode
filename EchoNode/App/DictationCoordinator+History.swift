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
    func insertAndRecord(_ capture: CapturedDictation, targeting bundleID: String?, element: AXUIElement?) async {
        if !capture.transcript.isEmpty {
            let method = await insertion.insert(capture.transcript, targeting: bundleID, element: element)
            if method == nil {
                Log.insertion.warning("Could not insert dictated text into the focused app")
            }
        }
        if capture.shouldPressEnter {
            insertion.pressReturnKey()
        }
        recordOnly(capture, targeting: bundleID)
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
    func recoverPendingRecording(_ samples: [Float]) async {
        let outcome = await transcriber.transcribeOutcome(from: samples, bundleID: nil, url: nil)
        guard case let .transcribed(capture) = outcome, !capture.transcript.isEmpty else { return }
        history.record(
            text: capture.transcript,
            rawText: capture.rawTranscript,
            targetAppBundleID: nil,
            duration: capture.duration,
            engine: capture.engine.rawValue,
            tokenTimings: capture.tokenTimings
        )
        setOutcome(.recovered(capture))
    }
}
