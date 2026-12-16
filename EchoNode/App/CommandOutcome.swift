import Foundation

/// A completed Command Mode result, plus the instruction that produced it —
/// the instruction is kept for history (`rawText`) and for the auto-learn
/// heuristic, neither of which the final `text` alone can supply.
nonisolated struct CommandResult {
    let instruction: String
    let text: String
    /// The engine actually used — may differ from `SettingsStore.transcriptionEngine`
    /// if the frontmost app has a per-app engine override.
    let engine: TranscriptionEngineKind
}

/// Result of one Command Mode attempt, for user-visible status.
nonisolated enum CommandOutcome {
    case completed(CommandResult)
    /// VAD found nothing but silence, or the trimmed speech was too short
    /// to transcribe meaningfully.
    case silence
    /// Foundation Models is unavailable — Command Mode has no rule-based
    /// fallback for open-ended rewrite/generation. Reported only when Apple
    /// Intelligence is genuinely unavailable, never for a failed generation.
    case unavailable
    /// The instruction and selection did not fit Apple Intelligence's context
    /// window — the selection was too long, not the model unavailable.
    case contextTooLong
    /// Apple Intelligence answered with nothing usable.
    case emptyOutput
    /// The request was cancelled before it produced a result.
    case cancelled
    /// The frontmost app is disabled for Command Mode (Settings → Apps) — surfaced so the hotkey doesn't look silently broken.
    case disabled
    /// The transcription model isn't downloaded/loaded yet — surfaced
    /// upfront, before recording starts.
    case modelPreparing(progress: Double)
    /// Apple Intelligence failed to generate a result; raw technical `detail`
    /// is logged via `Log.ai` rather than shown untranslated to the user.
    case generationFailed(String)
    case failed(String)
    /// A start was refused because voice enrollment or launch recovery held
    /// the microphone/engine — surfaced so the hotkey doesn't look broken.
    case captureReserved(CaptureReservation)
    /// A saved Transform preset was applied to the current selection —
    /// kept distinct from `.completed` since there's no spoken instruction
    /// or transcription engine behind it, just a stored one.
    case transformCompleted(presetName: String, text: String)
    /// Running a Transform needs a selection — unlike spoken Command Mode,
    /// there's no "generate inline" fallback for a preset instruction.
    case nothingSelected
    /// The focused field is a password or other protected field (or couldn't
    /// be checked), so nothing was read from it and nothing was generated.
    case protectedField

    /// The outcome for a start refused in `phase`, or `nil` when the phase
    /// is not an exclusive reservation (a busy cycle already shows its own
    /// phase in the menu bar).
    static func refusedStart(during phase: AppPhase) -> CommandOutcome? {
        phase.captureReservation.map(CommandOutcome.captureReserved)
    }

    var statusDescription: String {
        switch self {
        case let .completed(result):
            // `result.text` is the AI-rewritten/generated content in whatever
            // language the user was working in — never translated, only the
            // surrounding wrapper text is looked up.
            String(localized: "Last command: \u{201C}\(result.text)\u{201D}")
        case .silence:
            String(localized: "Last command: no instruction heard")
        case .unavailable:
            String(localized: "Command Mode needs Apple Intelligence, which is unavailable right now.")
        case .contextTooLong:
            String(localized: "That selection is too long for Apple Intelligence — try a shorter passage.")
        case .emptyOutput:
            String(localized: "Apple Intelligence couldn\u{2019}t finish that command — try again.")
        case .cancelled:
            String(localized: "Command Mode was cancelled.")
        case .disabled:
            String(localized: "Command Mode is turned off for this app (Settings → Apps).")
        case let .modelPreparing(progress):
            ModelPreparingStatus.message(progress: progress)
        case let .captureReserved(reservation):
            switch reservation {
            case .voiceEnrollment:
                String(localized: "Command Mode did not start — voice enrollment was in progress.")
            case .recordingRecovery:
                String(localized: "Command Mode did not start — a recovered recording was still being transcribed.")
            case .updateInstall:
                String(
                    localized: """
                    Command Mode did not start — EchoNode is restarting to install an update. \
                    If it doesn\u{2019}t restart, quit and reopen EchoNode.
                    """
                )
            }
        case .generationFailed:
            // Raw framework details are logged through `Log.ai` so users see a
            // clean localized message rather than untranslated Apple errors.
            String(localized: "Command failed — Apple Intelligence couldn\u{2019}t complete the request. Try again.")
        case let .failed(message):
            // `message` is a localized capture/transcription status message,
            // bounded so unexpected text can't blow up the menu bar row.
            String(localized: "Command failed: \(StatusMessageFormatting.truncatedError(message))")
        case let .transformCompleted(presetName, _):
            // Deliberately no result preview here — same reasoning as
            // `CaptureOutcome.recovered`'s status message: the result is
            // already inserted where the user can see it, so the status
            // line only needs to confirm which transform ran. Single
            // expression, deliberately: the moment any one branch needs more
            // than one statement, every branch here would need an explicit
            // `return`.
            String(localized: "Transform \u{201C}\(presetName)\u{201D} applied.")
        case .nothingSelected:
            String(localized: "Select some text first, then choose a transform.")
        case .protectedField:
            String(localized: "EchoNode didn\u{2019}t read that field because it is protected or couldn\u{2019}t be checked.")
        }
    }
}
