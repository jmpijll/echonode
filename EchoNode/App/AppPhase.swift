/// A phase of the dictation pipeline.
///
/// This is a pure state machine: later milestones drive transitions from hotkey,
/// audio, and ASR events, but the validity rules live here and are unit-tested.
nonisolated enum AppPhase: String, CaseIterable {
    case idle
    case recording
    case transcribing
    /// A pause between transcription and insertion (Settings →
    /// Dictation) — only entered when "Uncertain words" is set to review before
    /// inserting and the transcript actually has a word below the
    /// confidence threshold. The floating HUD shows the raw transcript with
    /// uncertain words highlighted and waits for an explicit Insert/Discard
    /// choice; every other dictation skips this phase entirely (`.transcribing`
    /// → `.inserting` directly, unchanged from before this milestone).
    case reviewingLowConfidence
    /// A pause between transcription and insertion (Settings →
    /// Dictation) — only entered when voice lock is on, a speaker is
    /// enrolled, and this dictation's voice doesn't match closely enough
    /// (`VoiceLock.isMatch`). Its own dedicated phase rather than reusing
    /// `.reviewingLowConfidence`, matching this file's existing precedent
    /// of one phase per distinct concern (see `.generating` vs.
    /// `.transcribingFile`'s own doc comments) — a voice mismatch and a
    /// low-confidence transcript are unrelated questions that happen to
    /// share the same "pause before inserting" shape.
    case reviewingVoiceMismatch
    case inserting
    /// Foundation Models producing a result with no capture step at all
    /// (Transforms) — deliberately distinct from `.transcribing`,
    /// which implies audio was actually transcribed; a Transform runs
    /// directly on already-selected text.
    case generating
    /// Transcribing an existing audio file — its
    /// own case rather than reusing `.transcribing`, since that one's
    /// transition table deliberately only allows arriving from `.recording`
    /// (skipping straight from `.idle` there would weaken a real invariant
    /// for live dictation: you cannot transcribe audio that was never
    /// captured). A file transcription never records or inserts anywhere —
    /// it goes straight back to `.idle` once done.
    case transcribingFile
    /// The voice-enrollment recording (Settings → Dictation) holds the
    /// shared microphone from first sample to saved embedding, so a hotkey
    /// press can never start a dictation against — or stop — its capture.
    /// Like `.transcribingFile` it never inserts anywhere.
    case enrollingVoice
    /// Transcribing a recording salvaged after a crash, at launch, while the
    /// hotkeys are already live. Reserved so live dictation cannot overlap
    /// the same engine; the result goes to History, never into an app.
    case recoveringRecording
    /// The app has committed to relaunching itself to install an update
    /// (Sparkle, ADR 0009). Reserved so nothing new can start in the moment
    /// between that commitment and the process ending. Reachable only from
    /// `.idle`; it returns to `.idle` only when Sparkle reports that the install
    /// will not happen (the installer failed, or the update cycle ended).
    case installingUpdate

    /// Set for the phases that hold the microphone or an engine outside any
    /// dictation cycle — a start refused during one needs a status line of
    /// its own, since neither shows the HUD that would explain the wait.
    var captureReservation: CaptureReservation? {
        switch self {
        case .enrollingVoice: .voiceEnrollment
        case .recoveringRecording: .recordingRecovery
        case .installingUpdate: .updateInstall
        default: nil
        }
    }

    /// User-visible name for the menu bar status line and the HUD.
    var displayName: String {
        switch self {
        case .idle: String(localized: "Ready")
        case .recording: String(localized: "Recording…")
        case .transcribing: String(localized: "Transcribing…")
        case .reviewingLowConfidence: String(localized: "Review before inserting…")
        case .reviewingVoiceMismatch: String(localized: "Checking voice…")
        case .inserting: String(localized: "Typing…")
        case .generating: String(localized: "Applying transform…")
        case .transcribingFile: String(localized: "Transcribing file…")
        case .enrollingVoice: String(localized: "Enrolling voice…")
        case .recoveringRecording: String(localized: "Recovering recording…")
        case .installingUpdate: String(localized: "Restarting to update…")
        }
    }

    /// Whether the state machine allows moving from `self` to `next`.
    ///
    /// Happy path: idle → recording → transcribing → inserting → idle.
    /// Recording and transcribing may also abort straight back to idle
    /// (cancelled hold, empty transcript, engine failure). A Transform
    /// takes the parallel idle → generating → inserting → idle path,
    /// skipping recording/transcribing entirely since there's no audio. A
    /// file transcription takes the simplest path of all: idle →
    /// transcribingFile → idle — no insertion step, since the result goes
    /// to a sibling text file and the clipboard, never into any app.
    /// Voice enrollment, launch recovery and the update install take the same
    /// minimal shape — idle → phase → idle — and are reachable only from
    /// `.idle`, so nothing that is already capturing or transcribing can be
    /// interrupted.
    /// `reviewingLowConfidence` is an optional detour between
    /// transcribing and inserting: `.transcribing` → `.reviewingLowConfidence`
    /// → `.inserting` (confirmed) or → `.idle` (discarded) — never reachable
    /// from `.recording`/`.generating`/`.transcribingFile` directly, matching
    /// how only a real transcription result can have confidence data to
    /// review in the first place.
    func canTransition(to next: AppPhase) -> Bool {
        switch (self, next) {
        case (.idle, .recording),
             (.recording, .transcribing),
             (.recording, .idle),
             (.transcribing, .inserting),
             (.transcribing, .reviewingLowConfidence),
             (.transcribing, .reviewingVoiceMismatch),
             (.transcribing, .idle),
             (.reviewingLowConfidence, .inserting),
             (.reviewingLowConfidence, .idle),
             (.reviewingVoiceMismatch, .inserting),
             (.reviewingVoiceMismatch, .idle),
             (.inserting, .idle),
             (.idle, .generating),
             (.generating, .inserting),
             (.generating, .idle),
             (.idle, .transcribingFile),
             (.transcribingFile, .idle),
             (.idle, .enrollingVoice),
             (.enrollingVoice, .idle),
             (.idle, .recoveringRecording),
             (.recoveringRecording, .idle),
             (.idle, .installingUpdate),
             (.installingUpdate, .idle):
            true
        default:
            false
        }
    }
}

/// Which exclusive operation a refused dictation or Command Mode start
/// collided with.
nonisolated enum CaptureReservation {
    case voiceEnrollment
    case recordingRecovery
    case updateInstall
}
