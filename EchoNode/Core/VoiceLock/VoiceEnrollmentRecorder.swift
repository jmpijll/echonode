import Foundation
import Observation

/// The slice of `AudioCaptureService` enrollment needs — a seam so the
/// ownership rules can be tested without a microphone.
protocol EnrollmentCapturing: AnyObject {
    var isCapturing: Bool { get }
    func start(onSamples: (@Sendable ([Float]) -> Void)?) throws
    func stop() -> [Float]
}

extension AudioCaptureService: EnrollmentCapturing {}

/// The slice of `VoiceLockModel` enrollment needs.
protocol SpeakerEmbedding: AnyObject {
    var isReady: Bool { get }
    func prepare() async
    func embedding(from samples: [Float]) async -> [Float]?
}

extension VoiceLockModel: SpeakerEmbedding {}

/// Drives the "enroll your voice" recording flow (M51) — owns the actual
/// capture/extract/save lifecycle so `VoiceEnrollmentSheet` stays a plain
/// view over this type's `state`, the same "model owns behavior, view stays
/// dumb" split `AudioCaptureService`/`RecordingHUDView` already establish.
///
/// The recorder owns the shared microphone exclusively for the whole of a
/// recording: it reserves `AppState`'s `.enrollingVoice` phase before touching
/// capture (so a dictation hotkey is refused instead of sharing — and later
/// stopping — the same session), and gives the phase back on every terminal
/// path. Each `startRecording` opens a new session; `cancel()` closes it, so a
/// `finishRecording` still suspended in model preparation or embedding
/// extraction finds its session gone and neither saves nor changes state.
@MainActor @Observable final class VoiceEnrollmentRecorder: Identifiable {
    let id = UUID()

    enum State: Equatable {
        case idle
        case recording(elapsed: TimeInterval)
        case processing
        case succeeded
        case failed(String)
    }

    private(set) var state: State = .idle

    private let audio: any EnrollmentCapturing
    private let model: any SpeakerEmbedding
    private let store: VoiceEnrollmentStore
    private let appState: AppState
    private var tickTask: Task<Void, Never>?
    /// Identity of the live session; `nil` when none. Compared after every
    /// suspension in `finishRecording`.
    private var session: UUID?

    /// Below this, "Stop & Save" stays disabled — matches FluidAudio's own
    /// `DiarizerConfig.minEmbeddingUpdateDuration` guidance (`docs/M51-
    /// VOICELOCK-REPORT.md`'s round 1 found this exact threshold is where
    /// real false-rejects started, for very-short TTS probes).
    static let minimumDuration: TimeInterval = 2
    /// Auto-stops here even if the user never clicks "Stop & Save" —
    /// enough real speech for a reliable embedding without asking for an
    /// open-ended recording.
    static let maximumDuration: TimeInterval = 8

    init(audio: any EnrollmentCapturing, model: any SpeakerEmbedding, store: VoiceEnrollmentStore, appState: AppState) {
        self.audio = audio
        self.model = model
        self.store = store
        self.appState = appState
    }

    var canStopManually: Bool {
        if case let .recording(elapsed) = state {
            return elapsed >= Self.minimumDuration
        }
        return false
    }

    func startRecording() {
        guard case .idle = state else { return }
        // `AudioCaptureService.start` silently no-ops when a session is
        // already running, so check explicitly rather than "start" a capture
        // this recorder doesn't own.
        guard !audio.isCapturing, appState.transition(to: .enrollingVoice) else {
            state = .failed(String(localized: "Another recording or transcription is in progress. Finish it, then try again."))
            return
        }
        do {
            try audio.start(onSamples: nil)
        } catch {
            appState.transition(to: .idle)
            state = .failed(String(localized: "Could not start recording — check System Settings → Privacy & Security → Microphone."))
            return
        }
        let start = Date()
        session = UUID()
        state = .recording(elapsed: 0)
        tickTask = Task { [weak self] in
            while let self, !Task.isCancelled {
                try? await Task.sleep(for: .seconds(0.1))
                guard !Task.isCancelled else { return }
                let elapsed = Date().timeIntervalSince(start)
                guard case .recording = state else { return }
                if elapsed >= Self.maximumDuration {
                    await finishRecording()
                    return
                }
                state = .recording(elapsed: elapsed)
            }
        }
    }

    /// Stops capture, extracts an embedding, and saves it — the diarizer
    /// models download on first use here if they aren't already loaded
    /// (same "prepare on first real use" pattern
    /// `VocabularyBoostingModel`'s toggle already establishes), so the
    /// first-ever enrollment doubles as the model download.
    func finishRecording() async {
        guard case .recording = state, let session else { return }
        tickTask?.cancel()
        tickTask = nil
        let samples = audio.stop()
        state = .processing
        if !model.isReady {
            await model.prepare()
        }
        guard self.session == session else { return }
        let embedding = model.isReady ? await model.embedding(from: samples) : nil
        guard self.session == session else { return }
        self.session = nil
        appState.transition(to: .idle)
        guard let embedding else {
            state = .failed(String(localized: "Could not process that recording — try again."))
            return
        }
        store.save(embedding)
        state = .succeeded
    }

    /// Ends the session from any state — safe to call repeatedly, including
    /// from the sheet's disappearance. Stops capture only while this recorder
    /// is the one recording, and invalidates any in-flight processing so it
    /// can no longer save.
    func cancel() {
        tickTask?.cancel()
        tickTask = nil
        if case .recording = state {
            _ = audio.stop()
        }
        if session != nil {
            session = nil
            appState.transition(to: .idle)
        }
        state = .idle
    }
}
