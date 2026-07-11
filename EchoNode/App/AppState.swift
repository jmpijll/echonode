import Observation

/// Central observable app state, owning the dictation phase state machine.
///
/// M2+ services (hotkeys, capture, ASR, insertion) request transitions here;
/// invalid requests are rejected and logged rather than trapping, so a
/// misbehaving event source can never corrupt the phase.
@MainActor @Observable final class AppState {
    private(set) var phase: AppPhase = .idle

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
