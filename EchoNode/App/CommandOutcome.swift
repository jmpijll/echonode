import Foundation

/// A completed Command Mode result, plus the instruction that produced it —
/// the instruction is kept for history (`rawText`) and for the auto-learn
/// heuristic, neither of which the final `text` alone can supply.
nonisolated struct CommandResult {
    let instruction: String
    let text: String
    /// The engine actually used — may differ from `SettingsStore.transcriptionEngine`
    /// if the frontmost app has an M8 per-app engine override.
    let engine: TranscriptionEngineKind
}

/// Result of one Command Mode attempt, for user-visible status. Extracted
/// out of `CommandModeCoordinator.swift` (M24), the same reasoning
/// `CaptureOutcome.swift` already established for `DictationCoordinator`'s
/// own free-standing outcome type (v1.2) — purely to stay under
/// SwiftLint's file-length limit, not a behavior change.
nonisolated enum CommandOutcome {
    case completed(CommandResult)
    /// VAD found nothing but silence, or the trimmed speech was too short
    /// to transcribe meaningfully.
    case silence
    /// Foundation Models is unavailable — Command Mode has no rule-based
    /// fallback for open-ended rewrite/generation (ADR 0006).
    case unavailable
    /// The frontmost app is disabled for Command Mode (Settings → Per-App
    /// Settings, M8) — surfaced so the hotkey doesn't look silently broken.
    case disabled
    /// The transcription model isn't downloaded/loaded yet — surfaced
    /// upfront, before recording starts.
    case modelPreparing(progress: Double)
    case failed(String)
    /// A start was refused because voice enrollment or launch recovery held
    /// the microphone/engine — surfaced so the hotkey doesn't look broken.
    case captureReserved(CaptureReservation)
    /// A saved Transform preset (M16) was applied to the current selection —
    /// kept distinct from `.completed` since there's no spoken instruction
    /// or transcription engine behind it, just a stored one.
    case transformCompleted(presetName: String, text: String)
    /// Running a Transform needs a selection — unlike spoken Command Mode,
    /// there's no "generate inline" fallback for a preset instruction.
    case nothingSelected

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
            // surrounding wrapper text is looked up. Truncated (M11) so a long
            // result can't blow up the menu row.
            String(localized: "Last command: \u{201C}\(StatusMessageFormatting.truncatedPreview(result.text))\u{201D}")
        case .silence:
            String(localized: "Last command: no instruction heard")
        case .unavailable:
            String(localized: "Command Mode needs Apple Intelligence, which is unavailable right now.")
        case .disabled:
            String(localized: "Command Mode is turned off for this app (Settings → Per-App Settings).")
        case let .modelPreparing(progress):
            ModelPreparingStatus.message(progress: progress)
        case let .captureReserved(reservation):
            switch reservation {
            case .voiceEnrollment:
                String(localized: "Command Mode did not start — voice enrollment was in progress.")
            case .recordingRecovery:
                String(localized: "Command Mode did not start — a recovered recording was still being transcribed.")
            }
        case let .failed(message):
            // `message` is a system/engine error description — not translated,
            // and truncated (M11) so a raw system error can't blow up the menu row.
            String(localized: "Command failed: \(StatusMessageFormatting.truncatedError(message))")
        case let .transformCompleted(presetName, _):
            // Deliberately no result preview here — same reasoning as
            // `CaptureOutcome.recovered`'s status message: the result is
            // already inserted where the user can see it, so the status
            // line only needs to confirm which transform ran. Single
            // expression, deliberately — see M15's note on this same
            // gotcha: the moment any one branch needs more than one
            // statement, every branch here would need an explicit `return`.
            String(localized: "Transform \u{201C}\(presetName)\u{201D} applied.")
        case .nothingSelected:
            String(localized: "Select some text first, then choose a transform.")
        }
    }
}
