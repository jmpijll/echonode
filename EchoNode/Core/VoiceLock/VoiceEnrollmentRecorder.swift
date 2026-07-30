import Foundation
import Observation

/// Drives the "enroll your voice" recording flow (M51) — owns the actual
/// capture/extract/save lifecycle so `VoiceEnrollmentSheet` stays a plain
/// view over this type's `state`, the same "model owns behavior, view stays
/// dumb" split `AudioCaptureService`/`RecordingHUDView` already establish.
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

    private let audio: AudioCaptureService
    private let model: VoiceLockModel
    private let store: VoiceEnrollmentStore
    private var tickTask: Task<Void, Never>?
    private var startDate: Date?

    /// Below this, "Stop & Save" stays disabled — matches FluidAudio's own
    /// `DiarizerConfig.minEmbeddingUpdateDuration` guidance (`docs/M51-
    /// VOICELOCK-REPORT.md`'s round 1 found this exact threshold is where
    /// real false-rejects started, for very-short TTS probes).
    static let minimumDuration: TimeInterval = 2
    /// Auto-stops here even if the user never clicks "Stop & Save" —
    /// enough real speech for a reliable embedding without asking for an
    /// open-ended recording.
    static let maximumDuration: TimeInterval = 8

    init(audio: AudioCaptureService, model: VoiceLockModel, store: VoiceEnrollmentStore) {
        self.audio = audio
        self.model = model
        self.store = store
    }

    var canStopManually: Bool {
        if case let .recording(elapsed) = state {
            return elapsed >= Self.minimumDuration
        }
        return false
    }

    func startRecording() {
        guard case .idle = state else { return }
        do {
            try audio.start()
        } catch {
            state = .failed(String(localized: "Could not start recording — check System Settings → Privacy & Security → Microphone."))
            return
        }
        let start = Date()
        startDate = start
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
        guard case .recording = state else { return }
        tickTask?.cancel()
        tickTask = nil
        let samples = audio.stop()
        state = .processing
        if !model.isReady {
            await model.prepare()
        }
        guard model.isReady, let embedding = await model.embedding(from: samples) else {
            state = .failed(String(localized: "Could not process that recording — try again."))
            return
        }
        store.save(embedding)
        state = .succeeded
    }

    func cancel() {
        tickTask?.cancel()
        tickTask = nil
        if case .recording = state {
            _ = audio.stop()
        }
        state = .idle
    }
}
