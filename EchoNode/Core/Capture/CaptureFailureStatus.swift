import Foundation

/// Friendly, localized status messages for capture-level failures shared by
/// both coordinators' begin loops (M11 "nothing fails silently" pass) — kept
/// in one place so there's exactly one String Catalog key per message and
/// both dictation and Command Mode show identical wording. Previously these
/// paths only logged and returned, so the hotkey looked silently broken.
nonisolated enum CaptureFailureStatus {
    static var microphonePermissionMissing: String {
        String(localized: "Microphone access is needed — open Setup & Permissions from the menu bar to grant it.")
    }

    static var couldNotStartRecording: String {
        String(localized: "Could not start recording. Check that no other app is using the microphone, then try again.")
    }
}
