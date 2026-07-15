import AppKit
import Foundation
import Observation

/// One finished, transcribed dictation, inserted into the frontmost app and
/// recorded to history.
nonisolated struct CapturedDictation {
    let transcript: String
    /// The ASR output before the M5/M6 cleanup and polish stages — kept for
    /// history so a false-positive filler/correction removal is debuggable.
    let rawTranscript: String
    let duration: TimeInterval
    let shouldPressEnter: Bool
    /// The engine actually used — may differ from `SettingsStore.transcriptionEngine`
    /// if the frontmost app has an M8 per-app engine override.
    let engine: TranscriptionEngineKind
}

/// How the last dictation attempt ended, for user-visible status.
nonisolated enum CaptureOutcome {
    case transcribed(CapturedDictation)
    /// VAD found nothing but silence (e.g. an accidental hotkey tap), or the
    /// trimmed speech was too short for the ASR engine to process.
    case silence
    /// The frontmost app is disabled for dictation (Settings → Per-App
    /// Settings, M8) — surfaced so the hotkey doesn't look silently broken.
    case disabled
    /// The transcription model isn't downloaded/loaded yet — surfaced
    /// upfront, before recording starts, rather than letting the user
    /// speak and then wait through a long silent download on release.
    case modelPreparing(progress: Double)
    case failed(String)

    var statusDescription: String {
        switch self {
        case let .transcribed(capture) where capture.transcript.isEmpty:
            String(
                localized: "Last capture: \(capture.duration.formatted(.number.precision(.fractionLength(1)))) s, no words recognized"
            )
        case let .transcribed(capture):
            // `capture.transcript` is the user's own dictated/polished text — never
            // translated, only the surrounding wrapper text is looked up. Truncated
            // (M11) so a long dictation can't blow up the menu row.
            String(localized: "Last dictation: \u{201C}\(StatusMessageFormatting.truncatedPreview(capture.transcript))\u{201D}")
        case .silence:
            String(localized: "Last capture: no speech detected")
        case .disabled:
            String(localized: "Dictation is turned off for this app (Settings → Per-App Settings).")
        case let .modelPreparing(progress):
            ModelPreparingStatus.message(progress: progress)
        case let .failed(message):
            // `message` is a system/engine error description — not translated,
            // and truncated (M11) so a raw system error can't blow up the menu row.
            String(localized: "Last capture failed: \(StatusMessageFormatting.truncatedError(message))")
        }
    }
}

/// Conducts the dictation loop: hotkey edges → phase transitions → audio
/// capture → VAD trim. All phase changes go through `AppState.transition(to:)`.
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
        systemAudioMuter: SystemAudioMuter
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
    }

    /// Call once at app start: wires hotkey edges in and keeps the Fn event
    /// tap in sync with the Accessibility grant and the settings toggle.
    func activate() {
        hotkeys.onEdge = { [weak self] edge in self?.handle(edge: edge) }
        hotkeys.activate(accessibilityGranted: permissions.accessibility.isGranted)
        observeFnMonitorInputs()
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
        let intent = HotkeyIntentMapper.intent(for: edge, mode: settings.hotkeyMode, isDictating: isDictating)
        switch intent {
        case .begin:
            beginDictation()
        case .end:
            Task { await endDictation() }
        case nil:
            break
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
        do {
            try audio.start()
            hud.show()
            soundFeedback.playStart()
            systemAudioMuter.mute()
            scheduleAutoStop()
        } catch {
            Log.audio.error("Could not start capture: \(error.localizedDescription, privacy: .public)")
            appState.transition(to: .idle)
            isDictating = false
            setOutcome(.failed(CaptureFailureStatus.couldNotStartRecording))
        }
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
        let outcome = await transcribeOutcome(from: samples, bundleID: bundleID)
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
            engine: capture.engine
        )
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
                context: fieldContext,
                intensity: intensity,
                tone: settings.tone(for: appCategories.category(forBundleID: bundleID)),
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
        } catch {
            Log.asr.error("Transcription failed: \(error.localizedDescription, privacy: .public)")
            return .failed(error.localizedDescription)
        }
    }

    /// Re-arms observation of everything that determines whether the Fn tap
    /// should run; fires whenever onboarding grants Accessibility or the
    /// user flips the Fn setting.
    private func observeFnMonitorInputs() {
        withObservationTracking {
            _ = permissions.accessibility
            _ = settings.fnKeyEnabled
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                hotkeys.refreshFnMonitor(accessibilityGranted: permissions.accessibility.isGranted)
                observeFnMonitorInputs()
            }
        }
    }
}
