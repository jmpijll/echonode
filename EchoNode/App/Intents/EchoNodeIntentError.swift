import AppIntents
import Foundation

/// Errors an App Intent (M30) can throw — surfaced by Shortcuts/whatever
/// ran the automation, so each case needs a real, actionable message the
/// same way every other user-facing error in this app does (M11: nothing
/// fails silently), not a raw Swift error description.
nonisolated enum EchoNodeIntentError: Error, LocalizedError {
    /// `AppDependencies.shared` was `nil` — should only happen in the brief
    /// window before the app finishes launching; Shortcuts generally can't
    /// even resolve this intent until the app has run at least once.
    case appNotReady
    case busy
    case modelPreparing
    case transcriptionFailed(String)

    var errorDescription: String? {
        switch self {
        case .appNotReady:
            String(localized: "EchoNode isn't ready yet — try again in a moment.")
        case .busy:
            String(localized: "EchoNode is busy with something else right now — try again in a moment.")
        case .modelPreparing:
            String(localized: "EchoNode's transcription model is still downloading — try again once it's ready.")
        case let .transcriptionFailed(message):
            // `message` is a system/engine error description — not
            // translated, and truncated (M11 convention) so it can't blow
            // up whatever surfaces this in Shortcuts.
            String(localized: "Could not transcribe that file: \(StatusMessageFormatting.truncatedError(message))")
        }
    }
}
