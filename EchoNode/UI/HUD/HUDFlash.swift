import Foundation
import SwiftUI

/// Which recording the HUD pill is showing.
nonisolated enum HUDMode {
    case dictation
    case command
}

/// A short outcome message the HUD flashes after a dictation or command, for
/// results that would otherwise be visible only in the menu bar's status line.
nonisolated enum HUDFlash: Equatable, Hashable {
    case noSpeech
    case pastedViaClipboard
    case microphoneAccessNeeded
    case insertionFailed
    case historySaveFailed
    case insertionAndHistorySaveFailed
    case cleanupUndone
    case undoCopiedToClipboard
    case protectedFieldNotRead
    case languageSwitched(String)
    case languageSuggestionsOff
    case copiedToClipboard

    var message: String {
        switch self {
        case .noSpeech: String(localized: "No speech detected")
        case .pastedViaClipboard: String(localized: "Pasted via clipboard")
        case .microphoneAccessNeeded: String(localized: "Microphone access needed")
        case .insertionFailed: String(localized: "Couldn't insert — saved to History")
        case .historySaveFailed: String(localized: "Couldn't save to History")
        case .insertionAndHistorySaveFailed: String(localized: "Couldn't insert or save to History")
        case .cleanupUndone: String(localized: "Cleanup undone")
        case .undoCopiedToClipboard: String(localized: "Couldn't undo here — original copied")
        case .protectedFieldNotRead: String(localized: "Protected field — not read")
        case let .languageSwitched(name): String(localized: "Switched to \(name)")
        case .languageSuggestionsOff: String(localized: "Language suggestions off")
        case .copiedToClipboard: String(localized: "Copied to clipboard")
        }
    }

    var symbol: String {
        switch self {
        case .noSpeech: "waveform.slash"
        case .pastedViaClipboard: "doc.on.clipboard"
        case .microphoneAccessNeeded: "mic.slash.fill"
        case .insertionFailed, .historySaveFailed, .insertionAndHistorySaveFailed: "exclamationmark.triangle.fill"
        case .cleanupUndone: "arrow.uturn.backward"
        case .undoCopiedToClipboard: "doc.on.clipboard"
        case .protectedFieldNotRead: "lock.fill"
        case .languageSwitched: "globe"
        case .languageSuggestionsOff: "bell.slash"
        case .copiedToClipboard: "checkmark"
        }
    }

    /// Problems the user has to act on stay up a little longer than notices.
    var isProblem: Bool {
        switch self {
        case .microphoneAccessNeeded, .insertionFailed, .historySaveFailed, .insertionAndHistorySaveFailed,
             .undoCopiedToClipboard, .protectedFieldNotRead: true
        case .noSpeech, .pastedViaClipboard, .cleanupUndone, .languageSwitched, .languageSuggestionsOff, .copiedToClipboard: false
        }
    }

    /// The one thing the user can do about this alert, if there is one.
    /// Copy is offered wherever the text may not be where the user expects it
    /// (the insertion failed, or went through the clipboard, which is restored
    /// afterwards). Notices that need nothing, and alerts whose fix is already
    /// done (the original text was copied for them), carry no button.
    var action: HUDFlashAction? {
        switch self {
        case .microphoneAccessNeeded: .openSystemSettings
        case .insertionFailed, .pastedViaClipboard: .copyLastDictation
        case .noSpeech, .cleanupUndone, .undoCopiedToClipboard, .protectedFieldNotRead, .languageSwitched,
             .languageSuggestionsOff, .copiedToClipboard, .historySaveFailed, .insertionAndHistorySaveFailed: nil
        }
    }

    /// A button needs time to be found and hit, so an alert with one stays up
    /// longer than a plain problem, which stays up longer than a notice.
    var duration: Duration {
        if action != nil {
            .seconds(6)
        } else if isProblem {
            .seconds(3)
        } else {
            .milliseconds(1800)
        }
    }
}

/// What a flash's button does; `HUDPanelController` carries it out.
nonisolated enum HUDFlashAction: Equatable {
    /// Microphone access is missing: the Privacy pane where it is granted.
    case openSystemSettings
    /// Insertion failed: put the dictation on the clipboard instead.
    case copyLastDictation
}

/// The wording of the pill's "the microphone hears nothing" warning.
nonisolated enum SilentInputWarning {
    static func message(deviceName: String?) -> String {
        guard let deviceName, !deviceName.isEmpty else {
            return String(localized: "No sound from your microphone")
        }
        return String(localized: "No sound from \(deviceName)")
    }

    /// The message with the device name shortened in the middle until the whole
    /// message is no wider than `maxWidth` as `measure` reports it, keeping the
    /// start ("Alex's AirPods") and the end ("Pro Max") that tell two devices
    /// apart, but never below `shortestName` characters (the result may then
    /// still be wider than `maxWidth`). Measured, not counted: a name of emoji or
    /// wide letters is far wider than the same number of narrow ones. The tooltip
    /// and VoiceOver read the full name through `message(deviceName:)`.
    static func message(
        deviceName: String?, fittingWidth maxWidth: CGFloat, measure: (String) -> CGFloat, shortestName: Int = 2
    ) -> String {
        guard let deviceName, !deviceName.isEmpty else { return message(deviceName: nil) }
        let full = message(deviceName: deviceName)
        guard measure(full) > maxWidth else { return full }
        // The widest name that fits: `shortened(n)` is never wider than `shortened(n + 1)`.
        var low = max(2, shortestName), high = deviceName.count - 1, best: String?
        while low <= high {
            let middle = (low + high) / 2
            let candidate = message(deviceName: middleTruncated(deviceName, to: middle))
            if measure(candidate) <= maxWidth {
                best = candidate
                low = middle + 1
            } else {
                high = middle - 1
            }
        }
        return best ?? message(deviceName: middleTruncated(deviceName, to: max(2, shortestName)))
    }

    /// `text` cut to `limit` characters (grapheme clusters), the middle replaced by "…".
    static func middleTruncated(_ text: String, to limit: Int) -> String {
        guard text.count > limit, limit > 1 else { return text }
        let tail = (limit - 1) / 2
        let head = limit - 1 - tail
        return String(text.prefix(head)) + "…" + String(text.suffix(tail))
    }
}

extension InsertionDelivery {
    /// What, if anything, to flash once text has been delivered (or not).
    /// A plain Accessibility write needs no message.
    var hudFlash: HUDFlash? {
        switch self {
        case .failed: .insertionFailed
        case .copiedToClipboard: .copiedToClipboard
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
