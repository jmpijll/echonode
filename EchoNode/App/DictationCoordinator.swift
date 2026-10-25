import AppKit
import ApplicationServices
import Foundation
import Observation

/// Conducts the dictation loop: hotkey edges → phase transitions → audio capture → VAD trim (all via `AppState.transition(to:)`).
@MainActor @Observable final class DictationCoordinator {
    let appState: AppState
    let settings: SettingsStore
    private let permissions: PermissionsService
    private let hotkeys: HotkeyService
    private let audio: AudioCaptureService
    private let hud: HUDPanelController
    private let modelManager: ModelManager
    let insertion: InsertionService
    let history: HistoryStore
    private let appOverrides: AppOverrideStore
    /// The "captured samples → outcome" stage (VAD trim, override
    /// resolution, transcription, M22 boosting, enhancement) — extracted
    /// out of this class (M25 review), the same file-length reasoning that
    /// previously extracted `StreamingDictationController` (v1.2) and
    /// `DictationEnhancer` (M19); see its own doc comment.
    let transcriber: DictationOutcomeBuilder
    private let soundFeedback: SoundFeedback
    private let systemAudioMuter: SystemAudioMuter
    /// v1.2, opt-in — owns a live session's begin/feed/finish lifecycle;
    /// see its own doc comment for why it isn't just more of this class.
    private let streamingController: StreamingDictationController
    /// M15 — keeps the Fn/mouse-button taps in sync with settings/Accessibility.
    private let hotkeyMonitor: HotkeyMonitorController
    /// M32 — how long each hotkey source has been held, for `.hybrid` mode.
    private let pressTracker = HotkeyPressTracker()
    /// M49 — the low-confidence marker/review-before-insert feature; see
    /// its own doc comment for why it's a separate type.
    let confidenceReviewGate: LowConfidenceReviewGate
    /// M51 — the voice-lock feature; see its own doc comment.
    let voiceLockGate: VoiceLockGate
    private let voiceLockModel: VoiceLockModel
    private let voiceEnrollment: VoiceEnrollmentStore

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
    private let autoStopTimer = AutoStopTimer()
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
        streamingController: StreamingDictationController,
        voiceLockModel: VoiceLockModel,
        voiceEnrollment: VoiceEnrollmentStore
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
        self.voiceLockModel = voiceLockModel
        self.voiceEnrollment = voiceEnrollment
        confidenceReviewGate = LowConfidenceReviewGate(appState: appState, hud: hud)
        voiceLockGate = VoiceLockGate(appState: appState, hud: hud, model: voiceLockModel, enrollment: voiceEnrollment)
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
        autoStopTimer.cancel()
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
    func setOutcome(_ outcome: CaptureOutcome) {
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
        guard appState.phase == .idle else { return surfaceReservedStart() }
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
    /// against. It first prepares the engine (the first live dictation after a
    /// launch loads the model), so the microphone starts only once the engine
    /// is ready, and a preparation failure surfaces before any audio is captured.
    private func beginStreamingCapture(language: DictationLanguage, engine: TranscriptionEngineKind) {
        streamingBeginTask = Task { [weak self] in
            guard let self else { return }
            do {
                let terms = transcriber.currentVocabularyTerms
                let onSamples = try await streamingController.begin(
                    language: language, terms: terms, includeWordConfidence: settings.needsWordConfidence, using: engine
                )
                // Re-check after the await (M25 review fix): `endDictation`
                // itself waits for this task, but `abortIfActive` (the Quit
                // path) is synchronous and can't — if the dictation is no
                // longer live, close the just-begun session instead of
                // starting a microphone nothing will ever stop.
                guard isDictating, appState.phase == .recording else {
                    await streamingController.abort()
                    return
                }
                do {
                    try audio.start(onSamples: onSamples)
                } catch {
                    await streamingController.abort()
                    throw error
                }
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
        // A model that couldn't be prepared is a different problem from a
        // microphone that wouldn't start; say which.
        let message = (error as? TranscriptionError)?.errorDescription ?? CaptureFailureStatus.couldNotStartRecording
        setOutcome(.failed(message))
    }

    /// Resets what a streaming session locks in at begin time — shared by every path that can end one.
    private func clearActiveStreamingSession() {
        activeStreamingLanguage = nil
        activeStreamingEngine = nil
    }

    /// See `autoStopTimer`'s doc comment.
    private func scheduleAutoStop() {
        autoStopTimer.schedule(after: .seconds(SpeechTrimming.maximumRecordingDuration)) { [weak self] in
            guard let self, isDictating else { return }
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
        autoStopTimer.cancel()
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
        let inProcessTarget = insertion.captureInProcessTarget(bundleID: bundleID)
        let focusedElement = inProcessTarget == nil ? FocusedAXElement.current() : nil

        appState.transition(to: .transcribing)
        let outcomeResult: (outcome: CaptureOutcome, trimmedSamples: [Float]?) =
            if let language = activeStreamingLanguage, let engine = activeStreamingEngine {
                await transcriber.streamingOutcome(samples: samples, language: language, engine: engine, bundleID: bundleID, url: url)
            } else {
                await transcriber.transcribeOutcome(from: samples, bundleID: bundleID, url: url)
            }
        let (outcome, trimmedSamples) = outcomeResult
        clearActiveStreamingSession()
        setOutcome(outcome)

        appState.lastInsertionFlaggedLowConfidence = false
        if case let .transcribed(capture) = outcome, !capture.transcript.isEmpty || capture.shouldPressEnter {
            let hasLowConfidence = ConfidenceHighlighter.hasLowConfidenceWord(in: capture.tokenTimings)
            // `trimmedSamples` (M60 fix) — voice lock verifies against the
            // VAD-trimmed audio when it's available (batch path), falling
            // back to the raw recording only for streaming, which never
            // trims. See `DictationOutcomeBuilder.transcribeOutcome`'s doc
            // comment for the real accuracy cost untrimmed audio had.
            let shouldInsert = await resolveShouldInsert(
                capture: capture, samples: trimmedSamples ?? samples, hasLowConfidence: hasLowConfidence
            )

            if shouldInsert {
                appState.transition(to: .inserting)
                await insertAndRecord(capture, targeting: bundleID, element: focusedElement, inProcess: inProcessTarget)
                if settings.insertionConfidenceMarkerEnabled, hasLowConfidence {
                    await confidenceReviewGate.showMarkerBriefly()
                }
            } else {
                // Discarded: skip insertion, but the transcript still lands
                // in History so it isn't lost — same reasoning as an
                // insertion-failure path already uses.
                recordOnly(capture, targeting: bundleID)
            }
        }

        // Hide before the phase transition (M13) — see the same note on
        // `abortIfActive()`.
        hud.hide()
        appState.transition(to: .idle)
        appState.lastInsertionFlaggedLowConfidence = false
        isDictating = false
    }
}
