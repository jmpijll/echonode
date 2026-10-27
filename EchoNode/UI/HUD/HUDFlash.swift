import Foundation
import SwiftUI

/// Which recording the HUD pill is showing.
nonisolated enum HUDMode {
    case dictation
    case command
}

/// A short outcome message the HUD flashes after a dictation or command, for
/// results that would otherwise be visible only in the menu bar's status line.
nonisolated enum HUDFlash: Equatable {
    case noSpeech
    case pastedViaClipboard
    case microphoneAccessNeeded
    case insertionFailed
    case cleanupUndone
    case undoCopiedToClipboard
    case protectedFieldNotRead
    case languageSwitched(String)
    case languageSuggestionsOff

    var message: String {
        switch self {
        case .noSpeech: String(localized: "No speech detected")
        case .pastedViaClipboard: String(localized: "Pasted via clipboard")
        case .microphoneAccessNeeded: String(localized: "Microphone access needed")
        case .insertionFailed: String(localized: "Couldn't insert — saved to History")
        case .cleanupUndone: String(localized: "Cleanup undone")
        case .undoCopiedToClipboard: String(localized: "Couldn't undo here — original copied")
        case .protectedFieldNotRead: String(localized: "Protected field — not read")
        case let .languageSwitched(name): String(localized: "Switched to \(name)")
        case .languageSuggestionsOff: String(localized: "Language suggestions off")
        }
    }

    var symbol: String {
        switch self {
        case .noSpeech: "waveform.slash"
        case .pastedViaClipboard: "doc.on.clipboard"
        case .microphoneAccessNeeded: "mic.slash.fill"
        case .insertionFailed: "exclamationmark.triangle.fill"
        case .cleanupUndone: "arrow.uturn.backward"
        case .undoCopiedToClipboard: "doc.on.clipboard"
        case .protectedFieldNotRead: "lock.fill"
        case .languageSwitched: "globe"
        case .languageSuggestionsOff: "bell.slash"
        }
    }

    /// Problems the user has to act on stay up a little longer than notices.
    var isProblem: Bool {
        switch self {
        case .microphoneAccessNeeded, .insertionFailed, .undoCopiedToClipboard, .protectedFieldNotRead: true
        case .noSpeech, .pastedViaClipboard, .cleanupUndone, .languageSwitched, .languageSuggestionsOff: false
        }
    }

    var duration: Duration {
        isProblem ? .seconds(3) : .milliseconds(1800)
    }
}

/// The wording of the pill's "the microphone hears nothing" warning.
nonisolated enum SilentInputWarning {
    static func message(deviceName: String?) -> String {
        guard let deviceName, !deviceName.isEmpty else {
            return String(localized: "No sound from your microphone")
        }
        return String(localized: "No sound from \(deviceName)")
    }
}

extension InsertionDelivery {
    /// What, if anything, to flash once text has been delivered (or not).
    /// A plain Accessibility write needs no message.
    var hudFlash: HUDFlash? {
        switch self {
        case .failed: .insertionFailed
        case .delivered(via: .clipboardPaste): .pastedViaClipboard
        case .delivered, .inProcess: nil
        }
    }
}

extension CaptureOutcome {
    /// The HUD message for outcomes that need one; the rest are covered by
    /// the inserted text itself or by their own status line.
    var hudFlash: HUDFlash? {
        switch self {
        case .silence: .noSpeech
        case let .transcribed(capture) where capture.transcript.isEmpty && !capture.shouldPressEnter: .noSpeech
        default: nil
        }
    }
}

extension CommandOutcome {
    var hudFlash: HUDFlash? {
        switch self {
        case .silence: .noSpeech
        case .protectedField: .protectedFieldNotRead
        default: nil
        }
    }
}

/// Shows a `HUDFlash` on the HUD and takes it down again after its duration.
///
/// `present`/`dismiss` show and hide the panel itself; the presenter only
/// owns the message and the timer, so a new recording (which calls `cancel()`)
/// is never hidden by a flash that was already counting down.
@MainActor final class HUDFlashPresenter {
    private let appState: AppState
    private let timer: AutoStopTimer
    private let present: () -> Void
    private let dismiss: () -> Void

    init(
        appState: AppState,
        clock: any Clock<Duration> = ContinuousClock(),
        present: @escaping () -> Void,
        dismiss: @escaping () -> Void
    ) {
        self.appState = appState
        timer = AutoStopTimer(clock: clock)
        self.present = present
        self.dismiss = dismiss
        appState.observePhase { [weak self] phase in
            if phase != .idle {
                self?.cancel()
            }
        }
    }

    func flash(_ flash: HUDFlash, then after: (() -> Void)? = nil) {
        appState.hudFlash = flash
        present()
        timer.schedule(after: flash.duration) { [weak self] in
            self?.appState.hudFlash = nil
            self?.dismiss()
            after?()
        }
    }

    /// Drops any flash without hiding the panel — the caller is about to
    /// show something else in it.
    func cancel() {
        timer.cancel()
        appState.hudFlash = nil
    }
}
