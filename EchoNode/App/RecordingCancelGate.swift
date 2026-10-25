import Foundation

/// The rule for cancelling a recording: a short one is dropped on the first
/// request, a long one needs a second request while the confirmation is up.
nonisolated enum RecordingCancelPolicy {
    /// Recordings shorter than this cancel immediately.
    static let immediateCancelLimit: Duration = .seconds(3)
    /// How long a long recording waits for its confirming second request.
    static let confirmationWindow: Duration = .seconds(3)

    enum Decision: Equatable {
        case cancelNow
        case askConfirmation
    }

    static func decision(recordedFor elapsed: Duration, confirmationPending: Bool) -> Decision {
        confirmationPending || elapsed < immediateCancelLimit ? .cancelNow : .askConfirmation
    }
}

/// Turns Esc presses and the pill's ✕ into a cancel of the recording in
/// progress. Each coordinator owns one and calls `begin` once its microphone
/// is running and `end` on every way out of `.recording`.
///
/// Requests are ignored unless `appState.phase == .recording`, so the gate
/// can never cancel a transcription or an insertion.
@MainActor final class RecordingCancelGate {
    private let appState: AppState
    private let escapeMonitor: any EscapeKeyMonitoring
    private let confirmationTimer: AutoStopTimer
    private let now: () -> ContinuousClock.Instant
    private var startedAt: ContinuousClock.Instant?
    private var onCancel: (@MainActor () -> Void)?

    init(
        appState: AppState,
        escapeMonitor: any EscapeKeyMonitoring = EscapeKeyMonitor(),
        clock: any Clock<Duration> = ContinuousClock(),
        now: @escaping () -> ContinuousClock.Instant = { .now }
    ) {
        self.appState = appState
        self.escapeMonitor = escapeMonitor
        confirmationTimer = AutoStopTimer(clock: clock)
        self.now = now
    }

    /// `onCancel` tears the recording down. It runs synchronously inside the
    /// accepted request, with the gate already stopped, so the teardown has
    /// claimed the recording before any competing stop (hotkey release,
    /// auto-stop) can get a turn on the main actor.
    func begin(onCancel: @escaping @MainActor () -> Void) {
        self.onCancel = onCancel
        startedAt = now()
        appState.requestRecordingCancel = { [weak self] in self?.request() }
        escapeMonitor.onEscape = { [weak self] in self?.request() }
        if !escapeMonitor.start() {
            Log.app.warning("Esc-to-cancel unavailable — the pill's ✕ still works")
        }
    }

    /// Stops listening and clears any pending confirmation. Safe to call twice.
    func end() {
        escapeMonitor.stop()
        escapeMonitor.onEscape = nil
        confirmationTimer.cancel()
        appState.cancelConfirmationPending = false
        appState.requestRecordingCancel = nil
        startedAt = nil
        onCancel = nil
    }

    private func request() {
        guard appState.phase == .recording, let startedAt, let onCancel else { return }
        let decision = RecordingCancelPolicy.decision(
            recordedFor: startedAt.duration(to: now()), confirmationPending: appState.cancelConfirmationPending
        )
        switch decision {
        case .cancelNow:
            end()
            onCancel()
        case .askConfirmation:
            appState.cancelConfirmationPending = true
            confirmationTimer.schedule(after: RecordingCancelPolicy.confirmationWindow) { [weak self] in
                self?.appState.cancelConfirmationPending = false
            }
        }
    }
}
