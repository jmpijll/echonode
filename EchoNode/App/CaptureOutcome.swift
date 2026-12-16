import FluidAudio
import Foundation

/// Per-app-override resolution `DictationCoordinator.enhanceAndPolish` needs
/// — bundled into one type; both the streaming and non-streaming paths
/// resolve these together at their call site.
nonisolated struct DictationResolution {
    let language: DictationLanguage
    let intensity: CleanupIntensity
    /// Reads the field's text just before polish needs it, or `nil` when there is
    /// no field to read. Called only if polish will actually run.
    let fieldContext: (@MainActor () -> String?)?
    let bundleID: String?
}

/// One finished, transcribed dictation, inserted into the frontmost app and
/// recorded to history.
nonisolated struct CapturedDictation {
    let transcript: String
    /// The ASR output before the cleanup and polish stages — kept for
    /// history so a false-positive filler/correction removal is debuggable.
    let rawTranscript: String
    let duration: TimeInterval
    let shouldPressEnter: Bool
    /// The engine actually used — may differ from `SettingsStore.transcriptionEngine`
    /// if the frontmost app has a per-app engine override.
    let engine: TranscriptionEngineKind
    /// Per-word confidence (Settings → Dictation) for `rawTranscript`
    /// specifically — not `transcript`, since cleanup/polish can reword text
    /// enough that positions wouldn't line up. `nil` unless the experimental
    /// toggle was on for this dictation. Note: if vocabulary boosting
    /// also ran and actually changed a word, these timings still describe
    /// the *pre-boost* tokens — `ConfidenceHighlighter` degrades gracefully
    /// (skips a token it can't find in the text) rather than misaligning.
    let tokenTimings: [TokenTiming]?
}

/// How the last dictation attempt ended, for user-visible status.
nonisolated enum CaptureOutcome {
    case transcribed(CapturedDictation)
    /// A recording orphaned by a crash/force-quit mid-dictation, recovered
    /// and transcribed on the next launch — filed straight to History,
    /// never inserted anywhere (there's no real "frontmost app" context left
    /// for it after a fresh launch). Kept distinct from `.transcribed` so the
    /// status line can say what actually happened instead of looking like an
    /// ordinary dictation the user doesn't remember making.
    case recovered(CapturedDictation)
    /// An orphaned recording could not be recovered (damaged/unreadable spool,
    /// or repeated transcription failures exhausted the retry budget).
    case recoveryFailed
    /// VAD found nothing but silence (e.g. an accidental hotkey tap), or the
    /// trimmed speech was too short for the ASR engine to process.
    case silence
    /// The frontmost app is disabled for dictation (Settings → Apps) — surfaced so the hotkey doesn't look silently broken.
    case disabled
    /// The transcription model isn't downloaded/loaded yet — surfaced
    /// upfront, before recording starts, rather than letting the user
    /// speak and then wait through a long silent download on release.
    case modelPreparing(progress: Double)
    case failed(String)
    /// A start was refused because voice enrollment, launch recovery or an
    /// update install held the microphone/engine — surfaced so the hotkey doesn't look broken.
    case captureReserved(CaptureReservation)

    /// The outcome for a start refused in `phase`, or `nil` when the phase
    /// is not an exclusive reservation (a busy cycle already shows its own
    /// phase in the menu bar).
    static func refusedStart(during phase: AppPhase) -> CaptureOutcome? {
        phase.captureReservation.map(CaptureOutcome.captureReserved)
    }

    var logDescription: String {
        if case let .recovered(capture) = self {
            return capture.transcript
        }
        return statusDescription
    }

    var statusDescription: String {
        switch self {
        case let .transcribed(capture) where capture.transcript.isEmpty:
            String(
                localized: "Last capture: \(capture.duration.formatted(.number.precision(.fractionLength(1)))) s, no words recognized"
            )
        case let .transcribed(capture):
            // `capture.transcript` is the user's own dictated/polished text — never
            // translated, only the surrounding wrapper text is looked up.
            String(localized: "Last dictation: \u{201C}\(capture.transcript)\u{201D}")
        case .recovered:
            // Deliberately no transcript preview here — the full text is
            // already safely in History (the whole point of recovering it),
            // so the status line just needs to say what happened, not repeat it.
            String(localized: "Recovered a dictation after a restart — saved to History.")
        case .recoveryFailed:
            String(localized: "A recording from before the restart couldn\u{2019}t be recovered.")
        case .silence:
            String(localized: "Last capture: no speech detected")
        case .disabled:
            String(localized: "Dictation is turned off for this app (Settings → Apps).")
        case let .modelPreparing(progress):
            ModelPreparingStatus.message(progress: progress)
        case let .captureReserved(reservation):
            switch reservation {
            case .voiceEnrollment:
                String(localized: "Dictation did not start — voice enrollment was in progress.")
            case .recordingRecovery:
                String(localized: "Dictation did not start — a recovered recording was still being transcribed.")
            case .updateInstall:
                String(
                    localized: """
                    Dictation did not start — EchoNode is restarting to install an update. \
                    If it doesn\u{2019}t restart, quit and reopen EchoNode.
                    """
                )
            }
        case let .failed(message):
            // `message` is a system/engine error description — not translated.
            String(localized: "Last capture failed: \(message)")
        }
    }
}
