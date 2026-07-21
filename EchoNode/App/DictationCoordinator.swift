import AppKit
import ApplicationServices
import Foundation
import Observation

/// Conducts the dictation loop: hotkey edges → phase transitions → audio capture → VAD trim (all via `AppState.transition(to:)`).
@MainActor @Observable final class DictationCoordinator {
    private let appState: AppState
    private let settings: SettingsStore
    private let permissions: PermissionsService
    private let hotkeys: HotkeyService
    private let audio: AudioCaptureService
    private let hud: HUDPanelController
    private let modelManager: ModelManager
    private let insertion: InsertionService
    private let history: HistoryStore
    private let appOverrides: AppOverrideStore
    /// The "captured samples → outcome" stage (VAD trim, override
    /// resolution, transcription, M22 boosting, enhancement) — extracted
    /// out of this class (M25 review), the same file-length reasoning that
    /// previously extracted `StreamingDictationController` (v1.2) and
    /// `DictationEnhancer` (M19); see its own doc comment.
    private let transcriber: DictationOutcomeBuilder
    private let soundFeedback: SoundFeedback
    private let systemAudioMuter: SystemAudioMuter
    /// v1.2, opt-in — owns a live session's begin/feed/finish lifecycle;
    /// see its own doc comment for why it isn't just more of this class.
    private let streamingController: StreamingDictationController
    /// M15 — keeps the Fn/mouse-button taps in sync with settings/Accessibility.
    private let hotkeyMonitor: HotkeyMonitorController
    /// M32 — how long each hotkey source has been held, for `.hybrid` mode.
    private let pressTracker = HotkeyPressTracker()

    private(set) var lastOutcome: CaptureOutcome?
    /// When `lastOutcome` was last set — lets the menu bar hide a status
    /// line once it's old enough to no longer read as "just happened" (M11;
    /// this is a long-running menu-bar app, so a status from days ago could
    /// otherwise sit there looking current). See `lastOutcomeIsRecent`.
    private var lastOutcomeSetAt: Date?
    private static let outcomeDisplayWindow: TimeInterval = 10 * 60

    /// Whether `lastOutcome` is recent enough to still be worth showing.
    var lastOutcomeIsRecent: Bool {
        guard let lastOutcomeSetAt else { return false }
        return Date().timeIntervalSince(lastOutcomeSetAt) < Self.outcomeDisplayWindow
    }

    /// True from begin until the pipeline settles back to idle, so a
    /// push-to-talk release during trimming still maps to "end". Tracked
    /// locally rather than derived from `appState.phase` — that phase is
    /// now shared with `CommandModeCoordinator` (they're mutually exclusive
    /// via the same phase machine, but only one of them is ever the one
    /// actually running it).
    private(set) var isDictating = false
    /// Scheduled on a successful `beginDictation()`, cancelled on any normal
    /// end/abort — fires `endDictation()` itself if a recording is still
    /// running after `SpeechTrimming.maximumRecordingDuration`, so a
    /// forgotten toggle-mode recording can't grow the in-memory sample
    /// buffer forever.
    private var autoStopTask: Task<Void, Never>?
    /// Locked in by `beginDictation()` when streaming, alongside
    /// `activeStreamingEngine` — a session's language/engine can't change once audio is flowing.
    private var activeStreamingLanguage: DictationLanguage?
    private var activeStreamingEngine: TranscriptionEngineKind?
    /// The in-flight streaming begin work (M25 review fix): starting a
    /// streaming dictation awaits `streamingController.begin` in its own
    /// task, and `endDictation()` must wait for that task before tearing
    /// anything down — a sub-second press-and-release could otherwise run
    /// the entire end path *during* the begin await, after which the begin
    /// task's `audio.start(...)` would light up the microphone (plus HUD,
    /// start chime, and system-audio mute) for a dictation that had already
    /// ended, with nothing left to ever stop it.
    private var streamingBeginTask: Task<Void, Never>?

    init(
        appState: AppState,
        settings: SettingsStore,
        permissions: PermissionsService,
        hotkeys: HotkeyService,
        audio: AudioCaptureService,
        hud: HUDPanelController,
        modelManager: ModelManager,
        insertion: InsertionService,
        history: HistoryStore,
        appOverrides: AppOverrideStore,
        transcriber: DictationOutcomeBuilder,
        soundFeedback: SoundFeedback,
        systemAudioMuter: SystemAudioMuter,
        streamingController: StreamingDictationController
    ) {
        self.appState = appState
        self.settings = settings
        self.permissions = permissions
        self.hotkeys = hotkeys
        self.audio = audio
        self.hud = hud
        self.modelManager = modelManager
        self.insertion = insertion
        self.history = history
        self.appOverrides = appOverrides
        self.transcriber = transcriber
        self.soundFeedback = soundFeedback
        self.systemAudioMuter = systemAudioMuter
        self.streamingController = streamingController
        hotkeyMonitor = HotkeyMonitorController(hotkeys: hotkeys, permissions: permissions, settings: settings)
    }

    /// Call once at app start: wires hotkey edges, activates `hotkeyMonitor`.
    func activate() {
        hotkeys.onEdge = { [weak self] source, edge in self?.handle(source: source, edge: edge) }
        hotkeyMonitor.activate()
    }

    /// Called from the Quit menu item (M11) so a recording in progress never
    /// leaves system audio muted after the app exits — discards any captured
    /// audio rather than running the full transcribe/insert pipeline, since
    /// the app is terminating regardless. Safe to call unconditionally: a
    /// no-op when nothing is in progress, and safe even mid-transcription
    /// since `audio.stop()`/`systemAudioMuter.unmute()` are themselves
    /// idempotent (already-stopped/already-unmuted states just no-op).
    func abortIfActive() {
        guard isDictating else { return }
        autoStopTask?.cancel()
        autoStopTask = nil
        // Synchronous by necessity (called from Quit) — can't await
        // `streamingBeginTask` the way `endDictation` does, so the begin
        // task itself re-checks `isDictating` after its await and backs out
        // (closing its session, never starting the mic) once this has run.
        streamingBeginTask = nil
        _ = audio.stop()
        systemAudioMuter.unmute()
        clearActiveStreamingSession()
        appState.liveTranscript = ""
        // Hide before the phase transition (M13) — otherwise the HUD can
        // briefly re-render its idle content for one frame while still
        // visible, right before `hide()` actually removes it from screen.
        hud.hide()
        appState.transition(to: .idle)
        isDictating = false
    }

    /// Menu-bar entry point: always toggles, regardless of hotkey mode,
    /// because a menu click has no meaningful "release".
    func toggleDictation() {
        if isDictating {
            Task { await endDictation() }
        } else if appState.phase == .idle {
            beginDictation()
        }
    }

    /// M30 — deterministic start, for external triggers (a Shortcuts action
    /// or another script) that can't first check current state the way a
    /// menu click implicitly can (the user sees the label before clicking).
    /// A no-op if a dictation is already active, unlike `toggleDictation`,
    /// which would stop it — an automation that fires "start" twice in a
    /// row should never accidentally end a dictation it didn't ask to stop.
    func startDictation() {
        guard appState.phase == .idle else { return }
        beginDictation()
    }

    /// M30 — deterministic stop, symmetric with `startDictation`. A no-op
    /// if nothing is active.
    func stopDictation() async {
        guard isDictating else { return }
        await endDictation()
    }

    /// Every `lastOutcome` write goes through here so the staleness
    /// timestamp can never drift out of sync with it (M11).
    private func setOutcome(_ outcome: CaptureOutcome) {
        lastOutcome = outcome
        lastOutcomeSetAt = Date()
    }

    private func handle(source: HotkeySource, edge: HotkeyEdge) {
        let mode = settings.hotkeyMode(for: source)
        let heldDuration = pressTracker.heldDuration(for: source, edge: edge)
        switch HotkeyIntentMapper.intent(for: edge, mode: mode, isDictating: isDictating, heldDuration: heldDuration) {
        case .begin: beginDictation()
        case .end: Task { await endDictation() }
        case nil: break
        }
    }

    private func beginDictation() {
        guard appState.phase == .idle else { return }
        let bundleID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        let url = appOverrides.resolutionURL(forBundleID: bundleID)
        guard !appOverrides.isDisabled(bundleID: bundleID, url: url) else {
            Log.app.info("Dictation is disabled for the frontmost app")
            setOutcome(.disabled)
            return
        }
        permissions.refresh()
        guard permissions.microphone.isGranted else {
            Log.app.warning("Dictation requested without microphone permission")
            setOutcome(.failed(CaptureFailureStatus.microphonePermissionMissing))
            return
        }
        let engine = appOverrides.transcriptionEngine(forBundleID: bundleID, url: url, fallback: settings.transcriptionEngine)
        switch modelManager.status[engine] ?? .notDownloaded {
        case .ready:
            break
        case let .downloading(progress):
            setOutcome(.modelPreparing(progress: progress))
            return
        case .notDownloaded, .failed:
            // Not the common case — the default engine downloads proactively
            // at launch — but a per-app override to an engine that's never
            // been used needs the same "don't record into a silent wait" fix.
            Task { await modelManager.prepare(engine) }
            setOutcome(.modelPreparing(progress: 0))
            return
        }
        guard appState.transition(to: .recording) else { return }
        isDictating = true
        // Locked in now (v1.2) — re-resolving from a possibly-different
        // frontmost app in endDictation() would desync the coordinator.
        if engine.isStreaming {
            let language = appOverrides.language(forBundleID: bundleID, url: url, fallback: settings.dictationLanguage)
            activeStreamingLanguage = language
            activeStreamingEngine = engine
            beginStreamingCapture(language: language, engine: engine)
        } else {
            clearActiveStreamingSession()
            do {
                try audio.start()
                hud.show()
                soundFeedback.playStart()
                systemAudioMuter.mute()
                scheduleAutoStop()
            } catch {
                handleBeginCaptureFailure(error)
            }
        }
    }

    /// `streamingController.begin` must complete before the tap installs — its
    /// session setup establishes state a stray early chunk could otherwise land
    /// against — a small (sub-10ms; in-memory only) extra delay versus the non-streaming path.
    private func beginStreamingCapture(language: DictationLanguage, engine: TranscriptionEngineKind) {
        streamingBeginTask = Task { [weak self] in
            guard let self else { return }
            do {
                let terms = transcriber.currentVocabularyTerms
                let onSamples = try await streamingController.begin(
                    language: language, terms: terms, includeWordConfidence: settings.confidenceHighlightingEnabled, using: engine
                )
                // Re-check after the await (M25 review fix): `endDictation`
                // itself waits for this task, but `abortIfActive` (the Quit
                // path) is synchronous and can't — if the dictation is no
                // longer live, close the just-begun session instead of
                // starting a microphone nothing will ever stop.
                guard isDictating, appState.phase == .recording else {
                    _ = try? await streamingController.finish()
                    return
                }
                try audio.start(onSamples: onSamples)
                hud.show(expanded: true)
                soundFeedback.playStart()
                systemAudioMuter.mute()
                scheduleAutoStop()
            } catch {
                handleBeginCaptureFailure(error)
            }
        }
    }

    private func handleBeginCaptureFailure(_ error: Error) {
        Log.audio.error("Could not start capture: \(error.localizedDescription, privacy: .public)")
        appState.transition(to: .idle)
        isDictating = false
        clearActiveStreamingSession()
        streamingBeginTask = nil
        setOutcome(.failed(CaptureFailureStatus.couldNotStartRecording))
    }

    /// Resets what a streaming session locks in at begin time — shared by every path that can end one.
    private func clearActiveStreamingSession() {
        activeStreamingLanguage = nil
        activeStreamingEngine = nil
    }

    /// See `autoStopTask`'s doc comment.
    private func scheduleAutoStop() {
        autoStopTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(SpeechTrimming.maximumRecordingDuration))
            guard !Task.isCancelled, let self, isDictating else { return }
            Log.app.info("Auto-stopping dictation: reached the maximum recording length")
            await endDictation()
        }
    }

    private func endDictation() async {
        guard isDictating, appState.phase == .recording else { return }
        // A streaming dictation's begin work runs in its own task — wait
        // for it to fully complete (mic started, HUD shown, mute applied)
        // before tearing any of that down, so a sub-second press-and-release
        // still goes through one clean begin→end cycle instead of the end
        // path racing the begin path (M25 review fix; see
        // `streamingBeginTask`'s doc comment for the failure this caused).
        if let beginTask = streamingBeginTask {
            await beginTask.value
            streamingBeginTask = nil
            // Begin may have failed while this waited — in that case
            // `handleBeginCaptureFailure` already reset everything and
            // there's nothing to end.
            guard isDictating, appState.phase == .recording else { return }
        }
        autoStopTask?.cancel()
        autoStopTask = nil
        let samples = audio.stop()
        systemAudioMuter.unmute()
        soundFeedback.playStop()
        // Read once, here, and thread through — not re-read after
        // transcription/polish complete, which can take long enough for the
        // user to have switched apps by then. A single read keeps the
        // engine/language/intensity/tone resolved for this dictation
        // consistent with what history records and what insertion strategy
        // is chosen, matching CommandModeCoordinator's pattern. `url` is
        // read alongside `bundleID` for the same reason (M19) — re-reading
        // it separately later could resolve against a page the user has
        // since navigated away from. `focusedElement` (M27) closes the same
        // gap one layer deeper: even with `bundleID` locked, the actual AX
        // element insertion targets was still being re-read fresh at
        // insertion time — pinning it here means a slow AI-polish call can
        // no longer cause insertion to land in a different field/app than
        // the one the user was actually dictating into. See
        // `InsertionService.insert(_:targeting:element:)`'s doc comment.
        let bundleID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        let url = appOverrides.resolutionURL(forBundleID: bundleID)
        let focusedElement = FocusedAXElement.current()

        appState.transition(to: .transcribing)
        let outcome: CaptureOutcome = if let language = activeStreamingLanguage, let engine = activeStreamingEngine {
            await transcriber.streamingOutcome(samples: samples, language: language, engine: engine, bundleID: bundleID, url: url)
        } else {
            await transcriber.transcribeOutcome(from: samples, bundleID: bundleID, url: url)
        }
        clearActiveStreamingSession()
        setOutcome(outcome)

        if case let .transcribed(capture) = outcome, !capture.transcript.isEmpty || capture.shouldPressEnter {
            appState.transition(to: .inserting)
            await insertAndRecord(capture, targeting: bundleID, element: focusedElement)
        }

        // Hide before the phase transition (M13) — see the same note on
        // `abortIfActive()`.
        hud.hide()
        appState.transition(to: .idle)
        isDictating = false
    }

    /// Inserts the transcript into the frontmost app and records a history
    /// entry. Insertion failure is logged, not fatal — the text still lands
    /// in history so it isn't lost, and the user can copy it from there.
    private func insertAndRecord(_ capture: CapturedDictation, targeting bundleID: String?, element: AXUIElement?) async {
        if !capture.transcript.isEmpty {
            let method = await insertion.insert(capture.transcript, targeting: bundleID, element: element)
            if method == nil {
                Log.insertion.warning("Could not insert dictated text into the focused app")
            }
        }
        if capture.shouldPressEnter {
            insertion.pressReturnKey()
        }
        guard !capture.transcript.isEmpty else { return }
        history.record(
            text: capture.transcript,
            rawText: capture.rawTranscript,
            targetAppBundleID: bundleID,
            duration: capture.duration,
            engine: capture.engine.rawValue,
            tokenTimings: capture.tokenTimings
        )
    }

    /// Transcribes a recording recovered via `RecordingRecovery` at launch
    /// (M15) and files it straight to History — never `insertAndRecord`,
    /// since there's no real "frontmost app" to target right after a fresh
    /// launch. Reuses `transcribeOutcome` as-is with no target app context,
    /// then surfaces `.recovered` (not `.transcribed`) via the normal menu
    /// bar status line rather than a launch-time dialog.
    func recoverPendingRecording(_ samples: [Float]) async {
        let outcome = await transcriber.transcribeOutcome(from: samples, bundleID: nil, url: nil)
        guard case let .transcribed(capture) = outcome, !capture.transcript.isEmpty else { return }
        history.record(
            text: capture.transcript,
            rawText: capture.rawTranscript,
            targetAppBundleID: nil,
            duration: capture.duration,
            engine: capture.engine.rawValue,
            tokenTimings: capture.tokenTimings
        )
        setOutcome(.recovered(capture))
    }
}
