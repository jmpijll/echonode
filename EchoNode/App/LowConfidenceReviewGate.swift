import Foundation

/// M49's insertion-time confidence feature — extracted out of
/// `DictationCoordinator` (same file-length reasoning that already
/// extracted `StreamingDictationController`/`DictationEnhancer`; see their
/// own doc comments).
///
/// Two independent, Experimental-gated behaviors, both triggered by the
/// same condition (`ConfidenceHighlighter.hasLowConfidenceWord`):
/// - `awaitDecision`: pauses insertion and waits for an explicit
///   Insert/Discard choice (`reviewLowConfidenceBeforeInsertEnabled`).
/// - `showMarkerBriefly`: a passive, post-insertion flash, no pause
///   (`insertionConfidenceMarkerEnabled`).
///
/// Nemotron's confidence is hardcoded to 1.0 upstream, so neither behavior
/// ever triggers for it — no separate engine check needed anywhere here.
@MainActor final class LowConfidenceReviewGate {
    private let appState: AppState
    private let hud: HUDPanelController

    init(appState: AppState, hud: HUDPanelController) {
        self.appState = appState
        self.hud = hud
    }

    /// How long the passive marker stays visible before the HUD hides.
    private static let markerDuration: Double = 1.5
    /// How long `awaitDecision` waits for an explicit choice before
    /// defaulting to Discard — generous enough for a real glance-and-click,
    /// bounded so stepping away doesn't leave the app sitting in
    /// `.reviewingLowConfidence` indefinitely. Discard (not Insert) on
    /// timeout matches this codebase's fail-safe posture elsewhere: an
    /// unresolved uncertain case is safer held back than silently inserted.
    private static let reviewTimeout: Double = 20

    /// Pauses before insertion, showing the raw transcript with uncertain
    /// words highlighted, and waits for an explicit Insert/Discard choice
    /// (or the timeout above). Returns `true` to insert, `false` to discard.
    ///
    /// The review panel deliberately stays a non-activating `NSPanel` (see
    /// `HUDPanelController.showReview`) — it never becomes key, so it can
    /// never change what `NSWorkspace.shared.frontmostApplication` reports.
    /// That matters here specifically: `InsertionService`'s clipboard-paste
    /// fallback only fires when the frontmost app still matches the
    /// dictation's captured `bundleID` — if this panel became key while
    /// waiting on the user, that check would spuriously fail for every app
    /// needing the paste fallback, breaking insertion for exactly the
    /// dictations this feature is trying to protect. Mouse-only buttons are
    /// the deliberate cost of keeping that check correct.
    func awaitDecision(for capture: CapturedDictation) async -> Bool {
        appState.reviewRawTranscript = capture.rawTranscript
        appState.reviewTokenTimings = capture.tokenTimings ?? []
        appState.transition(to: .reviewingLowConfidence)
        hud.showReview()
        defer {
            appState.reviewDecisionHandler = nil
            appState.reviewRawTranscript = ""
            appState.reviewTokenTimings = []
        }
        return await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            var resumed = false
            let resume: (Bool) -> Void = { insert in
                guard !resumed else { return }
                resumed = true
                continuation.resume(returning: insert)
            }
            appState.reviewDecisionHandler = resume
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(Self.reviewTimeout))
                resume(false)
            }
        }
    }

    /// Flags `appState.lastInsertionFlaggedLowConfidence` for
    /// `markerDuration`, then clears it — `RecordingHUDView` renders the
    /// warning for exactly that window. The caller is still responsible
    /// for the final `hud.hide()`/`.idle` transition afterward.
    func showMarkerBriefly() async {
        appState.lastInsertionFlaggedLowConfidence = true
        try? await Task.sleep(for: .seconds(Self.markerDuration))
    }
}
