/// A phase of the dictation pipeline.
///
/// This is a pure state machine: later milestones drive transitions from hotkey,
/// audio, and ASR events, but the validity rules live here and are unit-tested.
nonisolated enum AppPhase: String, CaseIterable {
    case idle
    case recording
    case transcribing
    case inserting
    /// Foundation Models producing a result with no capture step at all
    /// (M16, Transforms) — deliberately distinct from `.transcribing`,
    /// which implies audio was actually transcribed; a Transform runs
    /// directly on already-selected text.
    case generating

    /// User-visible name for the menu bar status line and the HUD.
    var displayName: String {
        switch self {
        case .idle: String(localized: "Ready")
        case .recording: String(localized: "Recording…")
        case .transcribing: String(localized: "Transcribing…")
        case .inserting: String(localized: "Typing…")
        case .generating: String(localized: "Applying transform…")
        }
    }

    /// Whether the state machine allows moving from `self` to `next`.
    ///
    /// Happy path: idle → recording → transcribing → inserting → idle.
    /// Recording and transcribing may also abort straight back to idle
    /// (cancelled hold, empty transcript, engine failure). A Transform
    /// (M16) takes the parallel idle → generating → inserting → idle path,
    /// skipping recording/transcribing entirely since there's no audio.
    func canTransition(to next: AppPhase) -> Bool {
        switch (self, next) {
        case (.idle, .recording),
             (.recording, .transcribing),
             (.recording, .idle),
             (.transcribing, .inserting),
             (.transcribing, .idle),
             (.inserting, .idle),
             (.idle, .generating),
             (.generating, .inserting),
             (.generating, .idle):
            true
        default:
            false
        }
    }
}
