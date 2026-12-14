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

/// Used when services are disabled (screenshot runs, tests) so no global
/// shortcut handler is registered against `KeyboardShortcuts`.
@MainActor final class NoOpUndoShortcut: UndoShortcutArming {
    var onTrigger: (() -> Void)?

    func arm() {}
    func disarm() {}
}

/// Where an insertion is headed, with the field as it was just before.
struct InsertionTarget {
    let element: AXUIElement?
    let bundleID: String?
    /// `nil` when there was nothing to undo or the field could not be read.
    let before: FieldSnapshot?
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
    let shortcut: any UndoShortcutArming
    private let timer: AutoStopTimer
    private let present: () -> Void
    private let dismissPill: () -> Void
    private let flash: (HUDFlash) -> Void
    private var pending: PendingCleanupUndo?
    /// Called after an undo rewrote the field, so what watched it for
    /// corrections stops: that edit was not a correction.
    var onRestored: (() -> Void)?
    private var afterExpiry: (() -> Void)?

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
        appState.observePhase { [weak self] _ in self?.withdraw() }
    }

    var isOffering: Bool {
        pending != nil
    }

    /// Whether cleanup changed `capture` in a way that could be taken back:
    /// the raw transcript differs, and no Return followed the text (the field
    /// may have been submitted and cleared).
    static func canUndo(_ capture: CapturedDictation) -> Bool {
        !capture.shouldPressEnter && !capture.rawTranscript.isEmpty && capture.rawTranscript != capture.transcript
    }

    /// Reads the field `capture` is about to be inserted into; hand the result
    /// to `pending` afterwards. Nothing is read when there is nothing to undo,
    /// so ordinary dictations never touch the field.
    /// `alsoRead` asks for the field even when there is nothing to undo, for
    /// the feature that learns from corrections.
    func targetBeforeInserting(
        _ capture: CapturedDictation, element: AXUIElement?, bundleID: String?, alsoRead: Bool = false
    ) -> InsertionTarget {
        InsertionTarget(
            element: element, bundleID: bundleID,
            before: (alsoRead && !capture.shouldPressEnter) || Self.canUndo(capture) ? undoer.snapshot(of: element) : nil
        )
    }

    /// The proof that `capture` is now in the field of `target`, as it was
    /// read back right after delivery, or `nil` when that can't be shown.
    /// A dictation followed by Return has no anchor: the field may be gone.
    func anchor(for capture: CapturedDictation, delivery: InsertionDelivery, target: InsertionTarget) -> InsertionAnchor? {
        guard case let .delivered(via: method) = delivery, method != nil, !capture.shouldPressEnter else { return nil }
        return undoer.anchor(
            afterInserting: capture.transcript, element: target.element, bundleID: target.bundleID, before: target.before
        )
    }

    /// What can be undone about `capture` after `delivery`, or `nil` when
    /// nothing can: cleanup changed nothing, or the text never landed in
    /// another app's field. `anchor` is the field as read back right after the
    /// insertion (`anchor(for:delivery:target:)`); without it the offer can
    /// only copy.
    func pending(
        for capture: CapturedDictation, delivery: InsertionDelivery, anchor: InsertionAnchor?, entry: DictationHistoryEntry?
    ) -> PendingCleanupUndo? {
        guard case let .delivered(via: method) = delivery, method != nil, Self.canUndo(capture) else { return nil }
        return PendingCleanupUndo(rawText: capture.rawTranscript, anchor: anchor, entry: entry)
    }

    /// `afterExpiry` runs only when the offer runs its full window on its own.
    /// Use it for whatever the pill should show *after* the undo button rather
    /// than instead of it. Acting on the offer, or anything taking the pill
    /// over, drops it.
    func offer(_ pending: PendingCleanupUndo, then afterExpiry: (() -> Void)? = nil) {
        clear()
        self.pending = pending
        self.afterExpiry = afterExpiry
        appState.requestCleanupUndo = { [weak self] in self?.perform() }
        shortcut.onTrigger = { [weak self] in self?.perform() }
        shortcut.arm()
        present()
        timer.schedule(after: Self.window) { [weak self] in self?.expire() }
    }

    /// Withdraws the offer without touching the HUD, for anything that takes
    /// the panel over or dismisses it: a recording, Command Mode, file
    /// transcription, a flash, or the HUD hiding. The button and the shortcut
    /// stop at once rather than waiting for the window to lapse.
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
            onRestored?()
            flash(.cleanupUndone)
        case .copiedToClipboard:
            flash(.undoCopiedToClipboard)
        }
    }

    private func expire() {
        guard pending != nil else { return }
        let afterExpiry = afterExpiry
        clear()
        if appState.phase == .idle {
            dismissPill()
        }
        afterExpiry?()
    }

    private func clear() {
        timer.cancel()
        pending = nil
        afterExpiry = nil
        appState.requestCleanupUndo = nil
        shortcut.onTrigger = nil
        shortcut.disarm()
    }
}
