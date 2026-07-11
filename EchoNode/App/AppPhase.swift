/// A phase of the dictation pipeline.
///
/// This is a pure state machine: later milestones drive transitions from hotkey,
/// audio, and ASR events, but the validity rules live here and are unit-tested.
nonisolated enum AppPhase: String, CaseIterable, Sendable {
    case idle
    case recording
    case transcribing
    case inserting

    /// User-visible name for the menu bar status line and the future HUD.
    var displayName: String {
        switch self {
        case .idle: "Idle"
        case .recording: "Recording"
        case .transcribing: "Transcribing"
        case .inserting: "Inserting"
        }
    }

    /// Whether the state machine allows moving from `self` to `next`.
    ///
    /// Happy path: idle → recording → transcribing → inserting → idle.
    /// Recording and transcribing may also abort straight back to idle
    /// (cancelled hold, empty transcript, engine failure).
    func canTransition(to next: AppPhase) -> Bool {
        switch (self, next) {
        case (.idle, .recording),
             (.recording, .transcribing),
             (.recording, .idle),
             (.transcribing, .inserting),
             (.transcribing, .idle),
             (.inserting, .idle):
            true
        default:
            false
        }
    }
}
