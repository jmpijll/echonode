import Foundation

/// The continuation core shared by `LowConfidenceReviewGate.awaitDecision`
/// and `VoiceLockGate.awaitDecision` (audit finding, `docs/AUDIT-2026-07-30
/// .md` §3.1): both hand-rolled the same single-resume `withCheckedContinuation`
/// + timeout-task shape, and the M57 §1.1 bug lived precisely in the seam
/// between the two copies. Each gate still owns its own
/// `appState`/HUD state setup and `defer` cleanup around this call — only
/// the continuation/timeout machinery itself is shared.
@MainActor enum ReviewDecisionAwaiter {
    /// Waits for `appState.reviewDecisionHandler` to be invoked once, or for
    /// `timeout` seconds to elapse (defaulting to Discard — `false` — same
    /// fail-safe posture both gates already documented). Cancels the
    /// timeout task as soon as either fires, so it doesn't keep running
    /// (and holding its captures alive) past the point the review actually
    /// resolved.
    static func awaitDecision(appState: AppState, timeout: Double) async -> Bool {
        await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            var resumed = false
            var timeoutTask: Task<Void, Never>?
            let resume: (Bool) -> Void = { insert in
                guard !resumed else { return }
                resumed = true
                timeoutTask?.cancel()
                continuation.resume(returning: insert)
            }
            appState.reviewDecisionHandler = resume
            timeoutTask = Task { @MainActor in
                try? await Task.sleep(for: .seconds(timeout))
                guard !Task.isCancelled else { return }
                resume(false)
            }
        }
    }
}
