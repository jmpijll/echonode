import FluidAudio
import Observation

/// Central observable app state, owning the dictation phase state machine.
///
/// M2+ services (hotkeys, capture, ASR, insertion) request transitions here;
/// invalid requests are rejected and logged rather than trapping, so a
/// misbehaving event source can never corrupt the phase.
@MainActor @Observable final class AppState {
    private(set) var phase: AppPhase = .idle

    /// Growing live transcript from a streaming dictation (v1.2) — plain
    /// observable text, not a state-machine concept, so it isn't routed
    /// through `transition(to:)`. Empty except during an active streaming
    /// dictation; `DictationCoordinator` resets it at the start of every
    /// dictation and once the HUD hides. `CommandModeCoordinator` never
    /// touches it, so Command Mode's HUD is unaffected. Read directly by
    /// `RecordingHUDView` via the same shared `AppState` both coordinators
    /// and the HUD already use — avoids any construction-order problem
    /// (`HUDPanelController` is built before `DictationCoordinator` exists).
    var liveTranscript: String = ""

    /// The raw transcript + confidence to show while `phase ==
    /// .reviewingLowConfidence` (M49) — `RecordingHUDView` reads these
    /// directly, the same way it already reads `liveTranscript`. Empty/`nil`
    /// at every other phase; `DictationCoordinator` sets them right before
    /// transitioning into the review phase and clears them right after.
    var reviewRawTranscript: String = ""
    var reviewTokenTimings: [TokenTiming] = []

    /// Set only while `phase == .reviewingLowConfidence`; the HUD's
    /// Insert/Discard buttons call this directly (`true` = insert, `false`
    /// = discard) to resume `DictationCoordinator`'s awaiting continuation.
    /// A plain closure rather than routing through `transition(to:)` since
    /// this carries a decision, not a phase — the phase transition itself
    /// still happens in the coordinator, after the decision resolves.
    var reviewDecisionHandler: ((Bool) -> Void)?

    /// Set for a brief window right after inserting (M49's passive marker)
    /// when the transcript had a word below the confidence threshold and
    /// the marker toggle is on — `RecordingHUDView` swaps in a warning
    /// icon/label for that window instead of the usual "Typing…" spinner.
    /// `DictationCoordinator` recomputes this fresh for every dictation
    /// (never left over from a previous one).
    var lastInsertionFlaggedLowConfidence = false

    /// Attempts a phase transition. Returns `false` (leaving the phase
    /// unchanged) if the state machine forbids it.
    @discardableResult
    func transition(to next: AppPhase) -> Bool {
        guard phase.canTransition(to: next) else {
            Log.app.error(
                "Rejected phase transition \(self.phase.rawValue, privacy: .public) → \(next.rawValue, privacy: .public)"
            )
            return false
        }
        Log.app.debug("Phase \(self.phase.rawValue, privacy: .public) → \(next.rawValue, privacy: .public)")
        phase = next
        return true
    }
}
