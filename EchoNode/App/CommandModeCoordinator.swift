import AppKit
import Foundation
import KeyboardShortcuts
import Observation

/// A completed Command Mode result, plus the instruction that produced it —
/// the instruction is kept for history (`rawText`) and for the auto-learn
/// heuristic, neither of which the final `text` alone can supply.
nonisolated struct CommandResult {
    let instruction: String
    let text: String
    /// The engine actually used — may differ from `SettingsStore.transcriptionEngine`
    /// if the frontmost app has an M8 per-app engine override.
    let engine: TranscriptionEngineKind
}

/// Result of one Command Mode attempt, for user-visible status.
nonisolated enum CommandOutcome {
    case completed(CommandResult)
    /// VAD found nothing but silence, or the trimmed speech was too short
    /// to transcribe meaningfully.
    case silence
    /// Foundation Models is unavailable — Command Mode has no rule-based
    /// fallback for open-ended rewrite/generation (ADR 0006).
    case unavailable
    /// The frontmost app is disabled for Command Mode (Settings → Per-App
    /// Settings, M8) — surfaced so the hotkey doesn't look silently broken.
    case disabled
    /// The transcription model isn't downloaded/loaded yet — surfaced
    /// upfront, before recording starts.
    case modelPreparing(progress: Double)
    case failed(String)
    /// A saved Transform preset (M16) was applied to the current selection —
    /// kept distinct from `.completed` since there's no spoken instruction
    /// or transcription engine behind it, just a stored one.
    case transformCompleted(presetName: String, text: String)
    /// Running a Transform needs a selection — unlike spoken Command Mode,
    /// there's no "generate inline" fallback for a preset instruction.
    case nothingSelected

    var statusDescription: String {
        switch self {
        case let .completed(result):
            // `result.text` is the AI-rewritten/generated content in whatever
            // language the user was working in — never translated, only the
            // surrounding wrapper text is looked up. Truncated (M11) so a long
            // result can't blow up the menu row.
            String(localized: "Last command: \u{201C}\(StatusMessageFormatting.truncatedPreview(result.text))\u{201D}")
        case .silence:
            String(localized: "Last command: no instruction heard")
        case .unavailable:
            String(localized: "Command Mode needs Apple Intelligence, which is unavailable right now.")
        case .disabled:
            String(localized: "Command Mode is turned off for this app (Settings → Per-App Settings).")
        case let .modelPreparing(progress):
            ModelPreparingStatus.message(progress: progress)
        case let .failed(message):
            // `message` is a system/engine error description — not translated,
            // and truncated (M11) so a raw system error can't blow up the menu row.
            String(localized: "Command failed: \(StatusMessageFormatting.truncatedError(message))")
        case let .transformCompleted(presetName, _):
            // Deliberately no result preview here — same reasoning as
            // `CaptureOutcome.recovered`'s status message: the result is
            // already inserted where the user can see it, so the status
            // line only needs to confirm which transform ran. Single
            // expression, deliberately — see M15's note on this same
            // gotcha: the moment any one branch needs more than one
            // statement, every branch here would need an explicit `return`.
            String(localized: "Transform \u{201C}\(presetName)\u{201D} applied.")
        case .nothingSelected:
            String(localized: "Select some text first, then choose a transform.")
        }
    }
}

/// Conducts the Command Mode loop (ADR 0006): a dedicated hold-to-talk
/// hotkey → capture → transcribe the spoken instruction → rewrite the
/// current selection (or generate inline if nothing is selected) via
/// Foundation Models → insert the result. Shares `AppState`'s phase machine
/// with `DictationCoordinator`, so the two can never run concurrently.
@MainActor @Observable final class CommandModeCoordinator {
    private let appState: AppState
    private let settings: SettingsStore
    private let permissions: PermissionsService
    private let audio: AudioCaptureService
    private let hud: HUDPanelController
    private let vad: any VoiceActivityDetecting
    private let modelManager: ModelManager
    private let insertion: InsertionService
    private let history: HistoryStore
    private let dictionary: DictionaryStore
    private let appOverrides: AppOverrideStore
    private let commandSession: CommandModelSession
    private let soundFeedback: SoundFeedback
    private let systemAudioMuter: SystemAudioMuter

    private(set) var lastOutcome: CommandOutcome?
    /// See `DictationCoordinator.lastOutcomeSetAt` — same staleness mechanism (M11).
    private var lastOutcomeSetAt: Date?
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
    /// See `DictationCoordinator.autoStopTask` — same mechanism, same shape.
    /// Command Mode is hold-to-talk only (ADR 0006), so this mainly guards
    /// against a stuck key rather than a forgotten toggle, but the risk
    /// (an unbounded in-memory sample buffer) is identical.
    private var autoStopTask: Task<Void, Never>?
    /// Separate from `isRunning` on purpose (M16): a Transform never
    /// captures audio, so it should never make the menu bar's "Stop Command
    /// Mode" button appear — `appState.phase` (not this flag) is what
    /// actually keeps a Transform and a spoken command mutually exclusive.
    private(set) var isRunningTransform = false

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
        systemAudioMuter: SystemAudioMuter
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
        self.soundFeedback = soundFeedback
        self.systemAudioMuter = systemAudioMuter
    }

    /// Call once at app start. Hold-to-talk only (ADR 0006) — no toggle mode.
    func activate() {
        KeyboardShortcuts.onKeyDown(for: .commandMode) { [weak self] in self?.beginCommand() }
        KeyboardShortcuts.onKeyUp(for: .commandMode) { [weak self] in
            guard let self else { return }
            Task { await self.endCommand() }
        }
    }

    /// Called from the Quit menu item (M11) so a Command Mode recording in
    /// progress never leaves system audio muted after the app exits — see
    /// `DictationCoordinator.abortIfActive()`, the same shape.
    func abortIfActive() {
        guard isRunning else { return }
        autoStopTask?.cancel()
        autoStopTask = nil
        _ = audio.stop()
        systemAudioMuter.unmute()
        // Hide before the phase transition (M13) — see the note on
        // `DictationCoordinator.abortIfActive()`.
        hud.hide()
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
    /// timestamp can never drift out of sync with it (M11).
    private func setOutcome(_ outcome: CommandOutcome) {
        lastOutcome = outcome
        lastOutcomeSetAt = Date()
    }

    private func beginCommand() {
        guard appState.phase == .idle else { return }
        let bundleID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        let url = BrowserURLReader.currentURL(forBundleID: bundleID)
        guard !appOverrides.isDisabled(bundleID: bundleID, url: url) else {
            Log.app.info("Command Mode is disabled for the frontmost app")
            setOutcome(.disabled)
            return
        }
        permissions.refresh()
        guard permissions.microphone.isGranted else {
            Log.app.warning("Command Mode requested without microphone permission")
            setOutcome(.failed(CaptureFailureStatus.microphonePermissionMissing))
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
            hud.show()
            soundFeedback.playStart()
            systemAudioMuter.mute()
            scheduleAutoStop()
        } catch {
            Log.audio.error("Could not start capture: \(error.localizedDescription, privacy: .public)")
            appState.transition(to: .idle)
            isRunning = false
            setOutcome(.failed(CaptureFailureStatus.couldNotStartRecording))
        }
    }

    /// See `autoStopTask`'s doc comment.
    private func scheduleAutoStop() {
        autoStopTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(SpeechTrimming.maximumRecordingDuration))
            guard !Task.isCancelled, let self, isRunning else { return }
            Log.app.info("Auto-stopping Command Mode: reached the maximum recording length")
            await endCommand()
        }
    }

    private func endCommand() async {
        guard isRunning, appState.phase == .recording else { return }
        autoStopTask?.cancel()
        autoStopTask = nil
        let samples = audio.stop()
        systemAudioMuter.unmute()
        soundFeedback.playStop()
        // Read before transcription so it reflects what was selected when
        // the user finished speaking, not whatever is selected by the time
        // transcription completes.
        let selection = FocusedAXElement.currentSelection()
        let bundleID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        let url = BrowserURLReader.currentURL(forBundleID: bundleID)

        appState.transition(to: .transcribing)
        let outcome = await runCommand(from: samples, selection: selection, bundleID: bundleID, url: url)
        setOutcome(outcome)

        if case let .completed(result) = outcome {
            appState.transition(to: .inserting)
            await insertAndRecord(result, selection: selection, targeting: bundleID)
        }

        // Hide before the phase transition (M13) — see the note on
        // `abortIfActive()`.
        hud.hide()
        appState.transition(to: .idle)
        isRunning = false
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
            let enhancementLanguage = EnhancementLanguage.resolve(selected: language, detectedCode: transcript.detectedLanguageCode)
            // Light cleanup only — the full M5 pipeline's dictionary/snippet/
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
    /// both via the same mechanism, ADR 0006), auto-learns a personal
    /// dictionary correction when the rewrite looks like one, and records
    /// the result to history.
    private func insertAndRecord(_ result: CommandResult, selection: String?, targeting bundleID: String?) async {
        let method = await insertion.insert(result.text, targeting: bundleID)
        if method == nil {
            Log.insertion.warning("Could not insert Command Mode result into the focused app")
        }
        if CorrectionHeuristic.isLikelyCorrection(selection: selection, result: result.text), let selection {
            dictionary.learn(phrase: selection, correction: result.text)
            Log.ai.info("Learned a personal dictionary correction from Command Mode")
        }
        // No natural "duration" for a generated/rewritten result the way
        // dictation has a speech duration; recorded as 0.
        history.record(
            text: result.text, rawText: result.instruction, targetAppBundleID: bundleID, duration: 0, engine: result.engine.rawValue
        )
    }

    /// Runs a saved Transform preset (M16) against the current selection —
    /// the menu-triggered counterpart to `beginCommand`/`endCommand` above,
    /// skipping straight past the recording/transcribing steps since the
    /// instruction is already known and stored. Requires a non-empty
    /// selection: unlike spoken Command Mode, there's no "generate inline"
    /// fallback here — a Transform is specifically "rewrite what's selected."
    func runTransform(_ preset: TransformPreset) async {
        guard appState.phase == .idle else { return }
        let bundleID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        let url = BrowserURLReader.currentURL(forBundleID: bundleID)
        guard !appOverrides.isDisabled(bundleID: bundleID, url: url) else {
            Log.app.info("Command Mode is disabled for the frontmost app")
            setOutcome(.disabled)
            return
        }
        guard commandSession.isAvailable else {
            setOutcome(.unavailable)
            return
        }
        guard let selection = FocusedAXElement.currentSelection(), !selection.isEmpty else {
            setOutcome(.nothingSelected)
            return
        }
        guard appState.transition(to: .generating) else { return }
        isRunningTransform = true

        let outcome: CommandOutcome =
            if let result = await commandSession.run(instruction: preset.instruction, selectedText: selection) {
                .transformCompleted(presetName: preset.name, text: result)
            } else {
                .unavailable
            }
        setOutcome(outcome)

        if case let .transformCompleted(_, text) = outcome {
            appState.transition(to: .inserting)
            await insertAndRecordTransform(text, instruction: preset.instruction, targeting: bundleID)
        }
        appState.transition(to: .idle)
        isRunningTransform = false
    }

    /// See `insertAndRecord`'s doc comment — the Transform counterpart.
    /// Deliberately skips `CorrectionHeuristic`: that heuristic detects
    /// "the user spoke the right word to fix a mishearing," which doesn't
    /// apply to a deliberate preset rewrite.
    private func insertAndRecordTransform(_ text: String, instruction: String, targeting bundleID: String?) async {
        let method = await insertion.insert(text, targeting: bundleID)
        if method == nil {
            Log.insertion.warning("Could not insert Transform result into the focused app")
        }
        history.record(text: text, rawText: instruction, targetAppBundleID: bundleID, duration: 0, engine: "transform")
    }
}
