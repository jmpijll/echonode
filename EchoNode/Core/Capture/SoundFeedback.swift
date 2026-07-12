import AppKit

/// Short chimes marking the start/stop of a recording (M8) — shared by both
/// coordinators. Uses the built-in system sounds rather than bundling audio
/// assets; gated on `SettingsStore.soundFeedbackEnabled` (on by default).
@MainActor final class SoundFeedback {
    private let settings: SettingsStore

    init(settings: SettingsStore) {
        self.settings = settings
    }

    func playStart() {
        play("Tink")
    }

    func playStop() {
        play("Pop")
    }

    private func play(_ name: NSSound.Name) {
        guard settings.soundFeedbackEnabled else { return }
        NSSound(named: name)?.play()
    }
}
