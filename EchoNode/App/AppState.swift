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
