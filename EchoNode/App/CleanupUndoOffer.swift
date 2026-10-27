import ApplicationServices
import KeyboardShortcuts

/// The recorded shortcut that triggers "Undo cleanup", live only while an
/// offer is showing; faked in tests.
@MainActor protocol UndoShortcutArming: AnyObject {
    var onTrigger: (() -> Void)? { get set }
    func arm()
    func disarm()
}

/// Arms the user's recorded `.undoCleanup` combination only for the length of
/// an offer, so outside that window the key combination reaches the focused
/// app untouched.
@MainActor final class UndoKeyboardShortcut: UndoShortcutArming {
    var onTrigger: (() -> Void)?

    init() {
        KeyboardShortcuts.onKeyDown(for: .undoCleanup) { [weak self] in self?.onTrigger?() }
        KeyboardShortcuts.disable(.undoCleanup)
    }

    func arm() {
        KeyboardShortcuts.enable(.undoCleanup)
    }

    func disarm() {
        KeyboardShortcuts.disable(.undoCleanup)
    }
}

/// An insertion whose cleaned-up text can still be swapped for the raw
/// transcript.
struct PendingCleanupUndo {
    let rawText: String
    /// `nil` when the insertion could not be read back; undo then only copies.
    let anchor: InsertionAnchor?
    let entry: DictationHistoryEntry?
}

/// Offers "Undo cleanup" for a short window after an insertion whose final
/// text differs from the raw transcript, and carries the undo out through
/// `CleanupUndoer`'s checks. The pill's button and the recorded shortcut are
/// the two ways in; both end up in `perform()`.
///
/// The shortcut is armed only while the offer is live and a request is
/// ignored unless the app is idle, so it cannot fire during a recording.
/// Whether it is the right app and field is `CleanupUndoer`'s decision, made
/// at the moment of the request, never assumed from when the offer was made.
@MainActor final class CleanupUndoOffer {
    static let window: Duration = .seconds(8)

    private let appState: AppState
    private let undoer: CleanupUndoer
    private let history: HistoryStore
    private let shortcut: any UndoShortcutArming
    private let timer: AutoStopTimer
    private let present: () -> Void
    private let dismissPill: () -> Void
    private let flash: (HUDFlash) -> Void
    private var pending: PendingCleanupUndo?

    init(
        appState: AppState,
        undoer: CleanupUndoer,
        history: HistoryStore,
        shortcut: any UndoShortcutArming,
        clock: any Clock<Duration> = ContinuousClock(),
        present: @escaping () -> Void,
        dismissPill: @escaping () -> Void,
        flash: @escaping (HUDFlash) -> Void
    ) {
        self.appState = appState
        self.undoer = undoer
        self.history = history
        self.shortcut = shortcut
        timer = AutoStopTimer(clock: clock)
        self.present = present
        self.dismissPill = dismissPill
        self.flash = flash
    }

    var isOffering: Bool {
        pending != nil
    }

    /// What can be undone about `capture` after `delivery`, or `nil` when
    /// nothing can: cleanup changed nothing, nothing landed in another app's
    /// field, or a Return went out after the text (the field may have been
    /// submitted and cleared). Reads the field back now, while it still shows
    /// the insertion.
    func pending(
        for capture: CapturedDictation, delivery: InsertionDelivery, element: AXUIElement?, bundleID: String?,
        entry: DictationHistoryEntry?
    ) -> PendingCleanupUndo? {
        guard case let .delivered(via: method) = delivery, method != nil,
              !capture.shouldPressEnter, !capture.rawTranscript.isEmpty, capture.rawTranscript != capture.transcript
        else {
            return nil
        }
        let anchor = undoer.anchor(afterInserting: capture.transcript, element: element, bundleID: bundleID)
        return PendingCleanupUndo(rawText: capture.rawTranscript, anchor: anchor, entry: entry)
    }

    func offer(_ pending: PendingCleanupUndo) {
        clear()
        self.pending = pending
        appState.requestCleanupUndo = { [weak self] in self?.perform() }
        shortcut.onTrigger = { [weak self] in self?.perform() }
        shortcut.arm()
        present()
        timer.schedule(after: Self.window) { [weak self] in self?.expire() }
    }

    /// Withdraws the offer without touching the HUD — for a new recording,
    /// which takes the panel over itself.
    func withdraw() {
        clear()
    }

    func perform() {
        guard let pending, appState.phase == .idle else { return }
        clear()
        switch undoer.replace(pending.anchor, with: pending.rawText) {
        case .restored:
            if let entry = pending.entry {
                history.markCleanupUndone(entry)
            }
            flash(.cleanupUndone)
        case .copiedToClipboard:
            flash(.undoCopiedToClipboard)
        }
    }

    private func expire() {
        guard pending != nil else { return }
        clear()
        if appState.phase == .idle {
            dismissPill()
        }
    }

    private func clear() {
        timer.cancel()
        pending = nil
        appState.requestCleanupUndo = nil
        shortcut.onTrigger = nil
        shortcut.disarm()
    }
}
