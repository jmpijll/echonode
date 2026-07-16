import AppKit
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
    private let vad: any VoiceActivityDetecting
    private let modelManager: ModelManager
    private let insertion: InsertionService
    private let history: HistoryStore
    private let dictionary: DictionaryStore
    private let snippets: SnippetStore
    private let appCategories: AppCategoryStore
    private let appOverrides: AppOverrideStore
    private let polisher: FoundationModelsPolisher
    private let soundFeedback: SoundFeedback
    private let systemAudioMuter: SystemAudioMuter
    /// v1.2, opt-in — owns a live session's begin/feed/finish lifecycle;
    /// see its own doc comment for why it isn't just more of this class.
    private let streamingController: StreamingDictationController
    /// M15 — keeps the Fn/mouse-button taps in sync with settings/Accessibility.
    private let hotkeyMonitor: HotkeyMonitorController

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
    /// Locked in by `beginDictation()` when streaming; `endDictation()` uses
    /// this instead of re-resolving from a possibly-different frontmost app,
    /// since a session's language can't change once audio is flowing.
    private var activeStreamingLanguage: DictationLanguage?

    init(
        appState: AppState,
        settings: SettingsStore,
        permissions: PermissionsService,
        hotkeys: HotkeyService,
        audio: AudioCaptureService,
        hud: HUDPanelController,
        vad: any VoiceActivityDetecting,
        modelManager: ModelManager,
        insertion: InsertionService,
        history: HistoryStore,
        dictionary: DictionaryStore,
        snippets: SnippetStore,
        appCategories: AppCategoryStore,
        appOverrides: AppOverrideStore,
        polisher: FoundationModelsPolisher,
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
        self.vad = vad
        self.modelManager = modelManager
        self.insertion = insertion
        self.history = history
        self.dictionary = dictionary
        self.snippets = snippets
        self.appCategories = appCategories
        self.appOverrides = appOverrides
        self.polisher = polisher
        self.soundFeedback = soundFeedback
        self.systemAudioMuter = systemAudioMuter
        self.streamingController = streamingController
        hotkeyMonitor = HotkeyMonitorController(hotkeys: hotkeys, permissions: permissions, settings: settings)
    }

    /// Call once at app start: wires hotkey edges, activates `hotkeyMonitor`.
    func activate() {
        hotkeys.onEdge = { [weak self] edge in self?.handle(edge: edge) }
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
        _ = audio.stop()
        systemAudioMuter.unmute()
        activeStreamingLanguage = nil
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

    /// Every `lastOutcome` write goes through here so the staleness
    /// timestamp can never drift out of sync with it (M11).
    private func setOutcome(_ outcome: CaptureOutcome) {
        lastOutcome = outcome
        lastOutcomeSetAt = Date()
    }

    private func handle(edge: HotkeyEdge) {
        switch HotkeyIntentMapper.intent(for: edge, mode: settings.hotkeyMode, isDictating: isDictating) {
        case .begin: beginDictation()
        case .end: Task { await endDictation() }
        case nil: break
        }
    }

    private func beginDictation() {
        guard appState.phase == .idle else { return }
        let bundleID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        guard !appOverrides.isDisabled(bundleID: bundleID) else {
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
        let engine = appOverrides.transcriptionEngine(forBundleID: bundleID, fallback: settings.transcriptionEngine)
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
        // Locked in now (v1.2), not re-derived at end time — re-resolving
        // from a possibly-different frontmost app in endDictation() would
        // desync the coordinator from the session actually in flight.
        if engine == .nemotronStreaming {
            let language = appOverrides.language(forBundleID: bundleID, fallback: settings.dictationLanguage)
            activeStreamingLanguage = language
            beginStreamingCapture(language: language)
        } else {
            activeStreamingLanguage = nil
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

    /// `streamingController.begin` must complete before the tap installs —
    /// its session setup establishes state a stray early chunk could
    /// otherwise land against — a small (sub-10ms; in-memory only) extra
    /// delay versus the non-streaming path.
    private func beginStreamingCapture(language: DictationLanguage) {
        Task { [weak self] in
            guard let self else { return }
            do {
                let onSamples = try await streamingController.begin(language: language)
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

    /// `activeStreamingLanguage = nil` is a no-op for the non-streaming path.
    private func handleBeginCaptureFailure(_ error: Error) {
        Log.audio.error("Could not start capture: \(error.localizedDescription, privacy: .public)")
        appState.transition(to: .idle)
        isDictating = false
        activeStreamingLanguage = nil
        setOutcome(.failed(CaptureFailureStatus.couldNotStartRecording))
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
        // is chosen, matching CommandModeCoordinator's pattern.
        let bundleID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier

        appState.transition(to: .transcribing)
        let outcome: CaptureOutcome = if let language = activeStreamingLanguage {
            await streamingOutcome(recordedSampleCount: samples.count, language: language, bundleID: bundleID)
        } else {
            await transcribeOutcome(from: samples, bundleID: bundleID)
        }
        activeStreamingLanguage = nil
        setOutcome(outcome)

        if case let .transcribed(capture) = outcome, !capture.transcript.isEmpty || capture.shouldPressEnter {
            appState.transition(to: .inserting)
            await insertAndRecord(capture, targeting: bundleID)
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
    private func insertAndRecord(_ capture: CapturedDictation, targeting bundleID: String?) async {
        if !capture.transcript.isEmpty {
            let method = await insertion.insert(capture.transcript, targeting: bundleID)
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
            engine: capture.engine.rawValue
        )
    }

    /// Transcribes a recording recovered via `RecordingRecovery` at launch
    /// (M15) and files it straight to History — never `insertAndRecord`,
    /// since there's no real "frontmost app" to target right after a fresh
    /// launch. Reuses `transcribeOutcome` as-is with no target app context,
    /// then surfaces `.recovered` (not `.transcribed`) via the normal menu
    /// bar status line rather than a launch-time dialog.
    func recoverPendingRecording(_ samples: [Float]) async {
        let outcome = await transcribeOutcome(from: samples, bundleID: nil)
        guard case let .transcribed(capture) = outcome, !capture.transcript.isEmpty else { return }
        history.record(
            text: capture.transcript,
            rawText: capture.rawTranscript,
            targetAppBundleID: nil,
            duration: capture.duration,
            engine: capture.engine.rawValue
        )
        setOutcome(.recovered(capture))
    }

    private func transcribeOutcome(from samples: [Float], bundleID: String?) async -> CaptureOutcome {
        guard let trimmed = await SpeechTrimming.trimmedSpeech(in: samples, using: vad),
              trimmed.count >= SpeechTrimming.minimumTranscribableSamples
        else {
            return .silence
        }
        let duration = Double(trimmed.count) / AudioTapProcessor.targetSampleRate
        let fieldContext = FocusedAXElement.currentFieldText()
        let engine = appOverrides.transcriptionEngine(forBundleID: bundleID, fallback: settings.transcriptionEngine)
        let language = appOverrides.language(forBundleID: bundleID, fallback: settings.dictationLanguage)
        let intensity = appOverrides.cleanupIntensity(forBundleID: bundleID, fallback: settings.cleanupIntensity)
        do {
            let transcript = try await modelManager.transcribe(trimmed, language: language, using: engine)
            let resolution = DictationResolution(language: language, intensity: intensity, fieldContext: fieldContext, bundleID: bundleID)
            return await enhanceAndPolish(transcript, resolution: resolution, duration: duration, engine: engine)
        } catch {
            Log.asr.error("Transcription failed: \(error.localizedDescription, privacy: .public)")
            return .failed(error.localizedDescription)
        }
    }

    /// The streaming (v1.2) counterpart to `transcribeOutcome` — the ASR
    /// already ran live during recording via `appendSamples`; this just
    /// closes the session. No VAD trim needed: an all-silence recording
    /// simply comes back as empty text, falling into the same "no words
    /// recognized" status the non-streaming path already has for that case.
    private func streamingOutcome(recordedSampleCount: Int, language: DictationLanguage, bundleID: String?) async -> CaptureOutcome {
        let duration = Double(recordedSampleCount) / AudioTapProcessor.targetSampleRate
        let fieldContext = FocusedAXElement.currentFieldText()
        let intensity = appOverrides.cleanupIntensity(forBundleID: bundleID, fallback: settings.cleanupIntensity)
        do {
            let transcript = try await streamingController.finish()
            let resolution = DictationResolution(language: language, intensity: intensity, fieldContext: fieldContext, bundleID: bundleID)
            return await enhanceAndPolish(transcript, resolution: resolution, duration: duration, engine: .nemotronStreaming)
        } catch {
            Log.asr.error("Streaming transcription failed: \(error.localizedDescription, privacy: .public)")
            return .failed(error.localizedDescription)
        }
    }

    /// Shared tail of `transcribeOutcome`/`streamingOutcome` (v1.2 dedup):
    /// cleanup pipeline, AI polish, then build the outcome.
    private func enhanceAndPolish(
        _ transcript: Transcript,
        resolution: DictationResolution,
        duration: TimeInterval,
        engine: TranscriptionEngineKind
    ) async -> CaptureOutcome {
        let language = resolution.language
        let enhancementLanguage = EnhancementLanguage.resolve(selected: language, detectedCode: transcript.detectedLanguageCode)
        let enhanced = EnhancementPipeline.process(
            transcript.text,
            dictionary: dictionary.allReplacements(),
            snippets: snippets.allReplacements(),
            language: enhancementLanguage
        )
        let languageHint = PolishPromptBuilder.languageHint(selected: language, detectedCode: transcript.detectedLanguageCode)
        let polished = await polisher.polish(
            enhanced.text,
            context: resolution.fieldContext,
            intensity: resolution.intensity,
            tone: settings.tone(for: appCategories.category(forBundleID: resolution.bundleID)),
            languageHint: languageHint
        )
        return .transcribed(
            CapturedDictation(
                transcript: polished,
                rawTranscript: transcript.text,
                duration: duration,
                shouldPressEnter: enhanced.shouldPressEnter,
                engine: engine
            )
        )
    }
}
