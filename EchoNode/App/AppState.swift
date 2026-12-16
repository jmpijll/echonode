import FluidAudio
import Foundation
import Observation

/// Central observable app state, owning the dictation phase state machine.
///
/// Services (hotkeys, capture, ASR, insertion) request transitions here;
/// invalid requests are rejected and logged rather than trapping, so a
/// misbehaving event source can never corrupt the phase.
@MainActor @Observable final class AppState {
    private(set) var phase: AppPhase = .idle

    /// Growing live transcript from a streaming dictation — plain
    /// observable text, not a state-machine concept, so it isn't routed
    /// through `transition(to:)`. Empty except during an active streaming
    /// dictation; `DictationCoordinator` resets it at the start of every
    /// dictation and once the HUD hides. `CommandModeCoordinator` never
    /// touches it, so Command Mode's HUD is unaffected. Read directly by
    /// `RecordingHUDView` via the same shared `AppState` both coordinators
    /// and the HUD already use — avoids any construction-order problem
    /// (`HUDPanelController` is built before `DictationCoordinator` exists).
    var liveTranscript: String = ""

    /// The raw transcript + confidence to show while `phase ==
    /// .reviewingLowConfidence` — `RecordingHUDView` reads these
    /// directly, the same way it already reads `liveTranscript`. Empty/`nil`
    /// at every other phase; `DictationCoordinator` sets them right before
    /// transitioning into the review phase and clears them right after.
    var reviewRawTranscript: String = ""
    var reviewTokenTimings: [TokenTiming] = []

    /// The (final, polished) transcript to preview while `phase ==
    /// .reviewingVoiceMismatch` — unlike the low-confidence review
    /// above, there's no per-word highlight to show here, just enough
    /// context for the user to judge whether this dictation is worth
    /// inserting despite the voice-mismatch warning. Its own field, not
    /// reused from `reviewRawTranscript`, so the two unrelated review
    /// concerns (per `AppPhase.reviewingVoiceMismatch`'s own doc comment)
    /// don't share state that would need careful clearing between them.
    var voiceMismatchTranscript: String = ""

    /// Set only while `phase == .reviewingLowConfidence` or `==
    /// .reviewingVoiceMismatch`; the HUD's Insert/Discard buttons call this
    /// directly (`true` = insert, `false` = discard) to resume
    /// `DictationCoordinator`'s awaiting continuation. A plain closure
    /// rather than routing through `transition(to:)` since this carries a
    /// decision, not a phase — the phase transition itself still happens
    /// in the coordinator, after the decision resolves. Shared by both
    /// review phases since only one is ever active at a time (the
    /// coordinator awaits them sequentially, never concurrently).
    var reviewDecisionHandler: ((Bool) -> Void)?

    /// Set for a brief window right after inserting (the passive marker)
    /// when the transcript had a word below the confidence threshold and
    /// the marker toggle is on — `RecordingHUDView` swaps in a warning
    /// icon/label for that window instead of the usual "Typing…" spinner.
    /// `DictationCoordinator` recomputes this fresh for every dictation
    /// (never left over from a previous one).
    var lastInsertionFlaggedLowConfidence = false

    /// When the current recording began; `nil` outside `.recording`. The pill's
    /// elapsed timer counts from it.
    private(set) var recordingStartedAt: Date?

    #if DEBUG
        /// Makes a screenshot of the elapsed timer possible without waiting.
        func setRecordingStartForScreenshot(secondsAgo: TimeInterval) {
            recordingStartedAt = Date(timeIntervalSinceNow: -secondsAgo)
        }

        /// Test seam: replaces the wait between idle polls, so a test can hold
        /// a waiter and release it at an exact point instead of sleeping on the
        /// wall clock.
        @ObservationIgnored var pollWaitForTesting: ((Duration) async throws -> Void)?
    #endif

    /// Which kind of recording the HUD is showing. Command Mode sets it for
    /// the duration of its recording so the pill can say so; dictation (and
    /// every idle moment) leaves it at `.dictation`.
    var hudMode: HUDMode = .dictation

    /// A brief outcome message the HUD shows while idle ("No speech
    /// detected" and friends); `nil` the rest of the time. Owned by
    /// `HUDFlashPresenter`.
    var hudFlash: HUDFlash?

    /// True from the first Esc (or ✕ click) on a long recording until it is
    /// confirmed or the confirmation window lapses; the HUD asks "press Esc
    /// again" while it holds. Owned by `RecordingCancelGate`.
    var cancelConfirmationPending = false

    /// Set only while a recording can be cancelled; the pill's ✕ button calls
    /// it, the same closure-for-a-decision shape as `reviewDecisionHandler`.
    var requestRecordingCancel: (() -> Void)?

    /// Set only while "Undo cleanup" is on offer after an insertion; the
    /// pill's button calls it, the same closure-for-a-decision shape as
    /// `requestRecordingCancel`. Owned by `CleanupUndoOffer`.
    var requestCleanupUndo: (() -> Void)?

    /// Set only while the pill offers to switch the dictation language after an
    /// insertion ("Dictate in German?"); its two buttons call into
    /// it. Owned by `LanguageSuggestionOffer`.
    var languageSuggestion: LanguageSuggestionPrompt?

    /// Everyone who wants to hear about a phase change: the undo offer and the
    /// word learner end what they are doing as soon as anything else starts.
    @ObservationIgnored private var phaseObservers: [(AppPhase) -> Void] = []

    /// Registers `observer` to be told, after every phase change, which phase
    /// the app is in now. Observers live as long as the state does.
    func observePhase(_ observer: @escaping (AppPhase) -> Void) {
        phaseObservers.append(observer)
    }

    /// Meeting Notes publishes its result (History entry, Markdown file) after
    /// its run has released the phase. While any publication is in flight the
    /// app is not idle for things that restart it.
    private(set) var publicationsInFlight = 0
    @ObservationIgnored private var publicationObservers: [() -> Void] = []

    /// Registers `observer` to be told when the last in-flight publication ends.
    func observePublicationsEnding(_ observer: @escaping () -> Void) {
        publicationObservers.append(observer)
    }

    func beginPublication() {
        publicationsInFlight += 1
    }

    func endPublication() {
        publicationsInFlight = max(0, publicationsInFlight - 1)
        if publicationsInFlight == 0 {
            publicationObservers.forEach { $0() }
        }
    }

    /// Attempts a phase transition. Returns `false` (leaving the phase
    /// unchanged) if the state machine forbids it.
    @discardableResult
    func transition(to next: AppPhase) -> Bool {
        guard phase.canTransition(to: next) else {
            Log.app.error(
                "Rejected phase transition \(self.phase.rawValue, privacy: .public) → \(next.rawValue, privacy: .public)"
            )
            return false
        }
        Log.app.debug("Phase \(self.phase.rawValue, privacy: .public) → \(next.rawValue, privacy: .public)")
        phase = next
        recordingStartedAt = next == .recording ? Date() : nil
        phaseObservers.forEach { $0(next) }
        return true
    }

    /// Suspends until the phase is `.idle`, then enters `phase` and returns
    /// `true`. For work that cannot be dropped when it loses the race for the
    /// app's single capture/engine slot (launch recovery owns samples already
    /// claimed off disk). Nothing suspends between the idle check and the
    /// transition, so nothing else can take the slot in between. Returns
    /// `false` without touching the phase if the calling task is cancelled
    /// while waiting, so the caller never releases a phase it does not hold.
    func enterWhenIdle(_ phase: AppPhase, pollInterval: Duration = .milliseconds(250)) async -> Bool {
        while self.phase != .idle {
            if Task.isCancelled {
                return false
            }
            do {
                try await waitForPollInterval(pollInterval)
            } catch {
                return false
            }
        }
        return !Task.isCancelled && transition(to: phase)
    }

    /// The wait between idle polls. `Task.sleep` throws on cancellation; the
    /// explicit check in `enterWhenIdle` also covers a test seam whose wait
    /// returns normally after the task was cancelled.
    private func waitForPollInterval(_ interval: Duration) async throws {
        #if DEBUG
            if let pollWaitForTesting {
                try await pollWaitForTesting(interval)
                return
            }
        #endif
        try await Task.sleep(for: interval)
    }
}
