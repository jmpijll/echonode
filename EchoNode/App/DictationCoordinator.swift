import Foundation
import Observation

/// One finished capture session: 16 kHz mono samples with silence trimmed.
/// M3 feeds this into transcription; until then it backs the menu-bar status
/// line so capture is verifiable by hand.
nonisolated struct CapturedDictation {
    let samples: [Float]
    let duration: TimeInterval
}

/// How the last dictation attempt ended, for user-visible status.
nonisolated enum CaptureOutcome {
    case speech(CapturedDictation)
    /// VAD found nothing but silence (e.g. an accidental hotkey tap).
    case silence

    var statusDescription: String {
        switch self {
        case let .speech(capture):
            "Last capture: \(capture.duration.formatted(.number.precision(.fractionLength(1)))) s of speech"
        case .silence:
            "Last capture: no speech detected"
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

    private(set) var lastOutcome: CaptureOutcome?

    /// True from begin until the pipeline settles back to idle, so a
    /// push-to-talk release during trimming still maps to "end".
    var isDictating: Bool {
        appState.phase != .idle
    }

    init(
        appState: AppState,
        settings: SettingsStore,
        permissions: PermissionsService,
        hotkeys: HotkeyService,
        audio: AudioCaptureService,
        hud: HUDPanelController,
        vad: any VoiceActivityDetecting
    ) {
        self.appState = appState
        self.settings = settings
        self.permissions = permissions
        self.hotkeys = hotkeys
        self.audio = audio
        self.hud = hud
        self.vad = vad
    }

    /// Call once at app start: wires hotkey edges in and keeps the Fn event
    /// tap in sync with the Accessibility grant and the settings toggle.
    func activate() {
        hotkeys.onEdge = { [weak self] edge in self?.handle(edge: edge) }
        hotkeys.activate(accessibilityGranted: permissions.accessibility.isGranted)
        observeFnMonitorInputs()
    }

    /// Menu-bar entry point: always toggles, regardless of hotkey mode,
    /// because a menu click has no meaningful "release".
    func toggleDictation() {
        if appState.phase == .recording {
            Task { await endDictation() }
        } else if appState.phase == .idle {
            beginDictation()
        }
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
        permissions.refresh()
        guard permissions.microphone.isGranted else {
            Log.app.warning("Dictation requested without microphone permission")
            return
        }
        guard appState.transition(to: .recording) else { return }
        do {
            try audio.start()
            hud.show()
        } catch {
            Log.audio.error("Could not start capture: \(error.localizedDescription, privacy: .public)")
            appState.transition(to: .idle)
        }
    }

    private func endDictation() async {
        guard appState.phase == .recording else { return }
        let samples = audio.stop()

        // The HUD shows this as processing; M3 replaces the tail of this
        // method with real transcription work in the same phase.
        appState.transition(to: .transcribing)
        lastOutcome = await trimOutcome(from: samples)
        appState.transition(to: .idle)
        hud.hide()
    }

    private func trimOutcome(from samples: [Float]) async -> CaptureOutcome {
        let secondsPerSample = 1.0 / AudioTapProcessor.targetSampleRate
        do {
            let ranges = try await vad.speechRanges(in: samples)
            guard let span = SpeechClipper.speechSpan(from: ranges, totalSamples: samples.count) else {
                return .silence
            }
            let trimmed = Array(samples[span])
            return .speech(CapturedDictation(samples: trimmed, duration: Double(trimmed.count) * secondsPerSample))
        } catch {
            // Fail open: dictated audio must never be lost to a missing or
            // broken VAD model (e.g. first-run download while offline).
            Log.audio.warning("VAD unavailable, keeping untrimmed audio: \(error.localizedDescription, privacy: .public)")
            guard !samples.isEmpty else { return .silence }
            return .speech(CapturedDictation(samples: samples, duration: Double(samples.count) * secondsPerSample))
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
