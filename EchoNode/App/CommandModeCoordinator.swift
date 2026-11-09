import AppKit
import ApplicationServices
import Foundation
import KeyboardShortcuts
import Observation

/// Conducts the Command Mode loop: a dedicated hold-to-talk
/// hotkey → capture → transcribe the spoken instruction → rewrite the
/// current selection (or generate inline if nothing is selected) via
/// Foundation Models → insert the result. Shares `AppState`'s phase machine
/// with `DictationCoordinator`, so the two can never run concurrently.
@MainActor @Observable final class CommandModeCoordinator {
    private let appState: AppState
    private let settings: SettingsStore
    private let permissions: PermissionsService
    private let audio: AudioCaptureService
    let hud: HUDPanelController
    private let vad: any VoiceActivityDetecting
    private let modelManager: ModelManager
    private let insertion: InsertionService
    private let history: HistoryStore
    private let dictionary: DictionaryStore
    private let appOverrides: AppOverrideStore
    private let commandSession: CommandModelSession
    private let prewarmer: DictationPrewarmer
    private let soundFeedback: SoundFeedback
    private let systemAudioMuter: SystemAudioMuter
    private let transformRunner: TransformRunner
    /// Reads the selection Command Mode, Transforms and Casing rewrite, never from a protected field.
    let selectionReader = SelectionReader()

    /// Esc / ✕ cancel for the recording in progress; see `cancelRecording()`.
    private let cancelGate: RecordingCancelGate

    private(set) var lastOutcome: CommandOutcome?
    /// See `DictationCoordinator.lastOutcomeSetAt` — same staleness mechanism.
    private(set) var lastOutcomeSetAt: Date?
    private static let outcomeDisplayWindow: TimeInterval = 10 * 60

    /// Whether `lastOutcome` is recent enough to still be worth showing.
    var lastOutcomeIsRecent: Bool {
        guard let lastOutcomeSetAt else { return false }
        return Date().timeIntervalSince(lastOutcomeSetAt) < Self.outcomeDisplayWindow
    }

    /// True from begin until the pipeline settles back to idle. Tracked
    /// locally, not derived from `appState.phase` — that phase is shared
    /// with `DictationCoordinator` (mutual exclusion via the same phase
    /// machine), but only one of them is ever the one actually running it.
    private(set) var isRunning = false
    /// See `DictationCoordinator.autoStopTimer` — same mechanism, same shape.
    /// Command Mode is hold-to-talk only, so this mainly guards
    /// against a stuck key rather than a forgotten toggle, but the risk
    /// (an unbounded in-memory sample buffer) is identical.
    private let autoStopTimer = AutoStopTimer()

    init(
        appState: AppState,
        settings: SettingsStore,
        permissions: PermissionsService,
        audio: AudioCaptureService,
        hud: HUDPanelController,
        vad: any VoiceActivityDetecting,
        modelManager: ModelManager,
        insertion: InsertionService,
        history: HistoryStore,
        dictionary: DictionaryStore,
        appOverrides: AppOverrideStore,
        commandSession: CommandModelSession,
        soundFeedback: SoundFeedback,
        systemAudioMuter: SystemAudioMuter,
        transformRunner: TransformRunner,
        prewarmer: DictationPrewarmer
    ) {
        self.appState = appState
        self.settings = settings
        self.permissions = permissions
        self.audio = audio
        self.hud = hud
        self.vad = vad
        self.modelManager = modelManager
        self.insertion = insertion
        self.history = history
        self.dictionary = dictionary
        self.appOverrides = appOverrides
        self.commandSession = commandSession
        self.prewarmer = prewarmer
        self.soundFeedback = soundFeedback
        self.systemAudioMuter = systemAudioMuter
        self.transformRunner = transformRunner
        cancelGate = RecordingCancelGate(appState: appState)
    }

    /// Call once at app start. Hold-to-talk only — no toggle mode.
    func activate() {
        KeyboardShortcuts.onKeyDown(for: .commandMode) { [weak self] in self?.beginCommand() }
        KeyboardShortcuts.onKeyUp(for: .commandMode) { [weak self] in
            guard let self else { return }
            Task { await self.endCommand() }
        }
    }

    /// Called from the Quit menu item so a Command Mode recording in
    /// progress never leaves system audio muted after the app exits — see
    /// `DictationCoordinator.abortIfActive()`, the same shape.
    func abortIfActive() {
        guard isRunning else { return }
        autoStopTimer.cancel()
        cancelGate.end()
        _ = audio.stop()
        systemAudioMuter.unmute()
        // Hide before the phase transition — see the note on
        // `DictationCoordinator.abortIfActive()`.
        hud.hide()
        appState.hudMode = .dictation
        appState.transition(to: .idle)
        isRunning = false
    }

    /// Drops the recording in progress without transcribing it: nothing is
    /// run, inserted or filed to History, and `audio.stop()` deletes the
    /// crash-recovery spool. See `RecordingCancelGate` for when this fires.
    private func cancelRecording() {
        guard isRunning, appState.phase == .recording else { return }
        autoStopTimer.cancel()
        cancelGate.end()
        _ = audio.stop()
        systemAudioMuter.unmute()
        soundFeedback.playStop()
        hud.hide()
        appState.hudMode = .dictation
        appState.transition(to: .idle)
        isRunning = false
    }

    /// Menu-bar entry point: always toggles, because a menu click has no
    /// meaningful "release".
    func toggleCommand() {
        if isRunning {
            Task { await endCommand() }
        } else if appState.phase == .idle {
            beginCommand()
        }
    }

    /// Every `lastOutcome` write goes through here so the staleness
    /// timestamp can never drift out of sync with it.
    func setOutcome(_ outcome: CommandOutcome) {
        lastOutcome = outcome
        lastOutcomeSetAt = Date()
        Log.app.info("Outcome: \(outcome.statusDescription, privacy: .private)")
    }

    /// Reads the frontmost app's bundle ID (and browser URL, if any) and
    /// checks the per-app "disable" override — identical setup shared by
    /// `beginCommand`, `runTransform`, and `runCasing`, each of
    /// which needs this exact check before doing anything else. `nil` means
    /// the caller already has its outcome set (`.disabled`) and should
    /// return immediately.
    private func resolvedFrontmostTarget() -> (bundleID: String?, url: String?)? {
        let bundleID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        let url = appOverrides.resolutionURL(forBundleID: bundleID)
        guard !appOverrides.isDisabled(bundleID: bundleID, url: url) else {
            Log.app.info("Command Mode is disabled for the frontmost app")
            setOutcome(.disabled)
            return nil
        }
        return (bundleID, url)
    }

    private func beginCommand() {
        guard appState.phase == .idle else {
            if let outcome = CommandOutcome.refusedStart(during: appState.phase) {
                setOutcome(outcome)
            }
            return
        }
        guard let (bundleID, url) = resolvedFrontmostTarget() else { return }
        permissions.refresh()
        guard permissions.microphone.isGranted else {
            Log.app.warning("Command Mode requested without microphone permission")
            setOutcome(.failed(CaptureFailureStatus.microphonePermissionMissing))
            hud.flash(.microphoneAccessNeeded)
            return
        }
        // Pre-flight check (synchronous — see CommandModelSession.isAvailable):
        // don't waste the user's time recording an instruction Command Mode
        // has no way to act on.
        guard commandSession.isAvailable else {
            Log.ai.warning("Command Mode requested but Apple Intelligence is unavailable")
            setOutcome(.unavailable)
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
            Task { await modelManager.prepare(engine) }
            setOutcome(.modelPreparing(progress: 0))
            return
        }
        guard appState.transition(to: .recording) else { return }
        isRunning = true
        do {
            try audio.start()
            appState.hudMode = .command
            hud.show()
            soundFeedback.playStart()
            systemAudioMuter.mute()
            scheduleAutoStop()
            cancelGate.begin { [weak self] in self?.cancelRecording() }
            // Commands always use Foundation Models, independently of dictation cleanup.
            prewarmer.beginRecording(intensity: .standard)
        } catch {
            Log.audio.error("Could not start capture: \(error.localizedDescription, privacy: .public)")
            appState.transition(to: .idle)
            isRunning = false
            setOutcome(.failed(CaptureFailureStatus.couldNotStartRecording))
        }
    }

    /// See `autoStopTimer`'s doc comment.
    private func scheduleAutoStop() {
        autoStopTimer.schedule(after: .seconds(SpeechTrimming.maximumRecordingDuration)) { [weak self] in
            guard let self, isRunning else { return }
            Log.app.info("Auto-stopping Command Mode: reached the maximum recording length")
            await endCommand()
        }
    }

    private func endCommand() async {
        guard isRunning, appState.phase == .recording else { return }
        autoStopTimer.cancel()
        cancelGate.end()
        let samples = audio.stop()
        systemAudioMuter.unmute()
        soundFeedback.playStop()
        // Read before transcription so it reflects what was selected when
        // the user finished speaking, not whatever is selected by the time
        // transcription completes. `element` pins the same focused
        // element for insertion, closing the gap where the AI rewrite call
        // gives the user time to switch windows/fields before the result is
        // actually inserted — see `InsertionService.insert(_:targeting:element:)`.
        let selectionRead = selectionReader.read()
        let element = FocusedAXElement.current(timeout: nil)
        let bundleID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        let url = appOverrides.resolutionURL(forBundleID: bundleID)
        // A protected field is neither read nor written to: no spoken
        // instruction may generate text into a password field either.
        let outcome: CommandOutcome
        if selectionRead == .refused {
            outcome = .protectedField
        } else {
            appState.transition(to: .transcribing)
            let selection = selectionRead.text
            outcome = await runCommand(from: samples, selection: selection, bundleID: bundleID, url: url)
        }
        setOutcome(outcome)

        var flash = outcome.hudFlash
        if case let .completed(result) = outcome {
            appState.transition(to: .inserting)
            flash = await insertAndRecord(result, selection: selectionRead.text, targeting: bundleID, element: element)
        }

        // Hide before the phase transition — see the note on
        // `abortIfActive()`.
        hud.hide()
        appState.hudMode = .dictation
        appState.transition(to: .idle)
        isRunning = false
        if let flash {
            hud.flash(flash)
        }
    }

    private func runCommand(from samples: [Float], selection: String?, bundleID: String?, url: String?) async -> CommandOutcome {
        guard let trimmed = await SpeechTrimming.trimmedSpeech(in: samples, using: vad, whisperMode: settings.whisperModeEnabled),
              trimmed.count >= SpeechTrimming.minimumTranscribableSamples
        else {
            return .silence
        }
        let engine = appOverrides.transcriptionEngine(forBundleID: bundleID, url: url, fallback: settings.transcriptionEngine)
        let language = appOverrides.language(forBundleID: bundleID, url: url, fallback: settings.dictationLanguage)
        do {
            let transcript = try await modelManager.transcribe(trimmed, language: language, using: engine)
            // The same universal, engine-agnostic signal `DictationOutcomeBuilder`
            // uses for plain dictation — closes the same Parakeet/Apple Speech gap
            // for a spoken Command Mode instruction.
            let detectedLanguageCode = TranscriptLanguageDetector.detect(transcript.text) ?? transcript.detectedLanguageCode
            let enhancementLanguage = EnhancementLanguage.resolve(selected: language, detectedCode: detectedLanguageCode)
            // Light cleanup only — the full pipeline's dictionary/snippet/
            // list-formatting stages don't apply to a spoken instruction.
            let instruction = TextNormalizer.normalize(FillerWordRemover.remove(from: transcript.text, language: enhancementLanguage))
            guard !instruction.isEmpty else { return .silence }

            guard let result = await commandSession.run(instruction: instruction, selectedText: selection) else {
                return .unavailable
            }
            return .completed(CommandResult(instruction: instruction, text: result, engine: engine))
        } catch {
            Log.asr.error("Command Mode transcription failed: \(error.localizedDescription, privacy: .public)")
            return .failed(error.localizedDescription)
        }
    }

    /// Inserts the result into the frontmost app (replacing the selection,
    /// or at the caret if there wasn't one — `InsertionService` already does
    /// both via the same mechanism), auto-learns a personal
    /// dictionary correction when the rewrite looks like one, and records
    /// the result to history.
    private func insertAndRecord(
        _ result: CommandResult, selection: String?, targeting bundleID: String?, element: AXUIElement?
    ) async -> HUDFlash? {
        let delivery = await InsertionDelivery(insertedVia: insertion.insert(result.text, targeting: bundleID, element: element))
        if !delivery.succeeded {
            Log.insertion.warning("Could not insert Command Mode result into the focused app")
        }
        Self.learnCorrection(from: result, replacing: selection, inserted: delivery.succeeded, into: dictionary)
        // No natural "duration" for a generated/rewritten result the way
        // dictation has a speech duration; recorded as 0.
        history.record(
            text: result.text, rawText: result.instruction, targetAppBundleID: bundleID, duration: 0, engine: result.engine.rawValue
        )
        return delivery.hudFlash
    }

    /// Runs a saved Transform preset against the current selection —
    /// the menu-triggered counterpart to `beginCommand`/`endCommand` above,
    /// skipping straight past the recording/transcribing steps since the
    /// instruction is already known and stored. Requires a non-empty
    /// selection: unlike spoken Command Mode, there's no "generate inline"
    /// fallback here — a Transform is specifically "rewrite what's selected."
    func runTransform(_ preset: TransformPreset) async {
        guard appState.phase == .idle, let (bundleID, _) = resolvedFrontmostTarget() else { return }
        guard commandSession.isAvailable else {
            setOutcome(.unavailable)
            return
        }
        guard let selection = selectionForMenuAction() else { return }
        // Pinned alongside `selection` — the AI rewrite call below can
        // take a moment, and insertion should still land in the field the
        // selection came from even if focus has since moved on.
        let element = FocusedAXElement.current(timeout: nil)
        guard appState.transition(to: .generating) else { return }

        let outcome = await transformRunner.presetOutcome(preset, selection: selection, commandSession: commandSession)
        setOutcome(outcome)

        if case let .transformCompleted(_, text) = outcome {
            appState.transition(to: .inserting)
            await transformRunner.insertAndRecord(
                text, rawText: preset.instruction, targeting: bundleID, element: element, engineTag: "transform"
            )
        }
        appState.transition(to: .idle)
    }

    /// Deterministic casing conversion, the menu-triggered counterpart
    /// to `runTransform` — but unlike a saved Transform (or spoken Command
    /// Mode), this needs no Foundation Models call at all: camelCase/
    /// snake_case/PascalCase/kebab-case each have exactly one correct
    /// answer per input, computed directly by `CasingConverter`. Works even
    /// when Apple Intelligence is unavailable, which is why there's no
    /// `commandSession.isAvailable` guard here unlike every other method in
    /// this coordinator.
    func runCasing(_ style: CasingStyle) async {
        guard appState.phase == .idle, let (bundleID, _) = resolvedFrontmostTarget() else { return }
        guard let selection = selectionForMenuAction() else { return }
        // Pinned alongside `selection` — same reasoning as `runTransform`,
        // even though `CasingConverter` itself is synchronous/instant: keeps
        // both menu-triggered rewrite paths consistent.
        let element = FocusedAXElement.current(timeout: nil)
        guard appState.transition(to: .generating) else { return }

        let text = CasingConverter.convert(selection, to: style)
        setOutcome(.transformCompleted(presetName: style.displayName, text: text))
        appState.transition(to: .inserting)
        await transformRunner.insertAndRecord(
            text, rawText: "casing:\(style.rawValue)", targeting: bundleID, element: element, engineTag: "casing"
        )

        appState.transition(to: .idle)
    }
}

#if DEBUG
    extension CommandModeCoordinator {
        /// Lets the screenshot run show a status line without running a command.
        func showOutcomeForScreenshot(_ outcome: CommandOutcome) {
            setOutcome(outcome)
        }
    }
#endif
