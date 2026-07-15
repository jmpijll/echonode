import AVFoundation
import Observation

nonisolated enum AudioCaptureError: Error, LocalizedError {
    /// No usable input device (or its format could not be converted).
    case inputUnavailable

    var errorDescription: String? {
        switch self {
        case .inputUnavailable:
            String(localized: "No microphone is available. Check your audio input and try again.")
        }
    }
}

/// Captures microphone audio via `AVAudioEngine` and hands back the whole
/// recording as 16 kHz mono Float32 samples on `stop()`.
///
/// A fresh engine is built per session so default-input-device changes
/// between dictations are picked up. `level` is a smoothed 0…1 meter value
/// published on the main actor for the recording HUD.
@MainActor @Observable final class AudioCaptureService {
    private(set) var isCapturing = false
    private(set) var level: Float = 0

    private var engine: AVAudioEngine?
    private var processor: AudioTapProcessor?

    /// `onSamples`: live consumer for streaming transcription (v1.2) —
    /// invoked with each converted 16 kHz mono chunk as it arrives, in
    /// addition to (not instead of) the normal accumulation `stop()`
    /// returns. `nil` for a non-streaming dictation, unchanged behavior.
    func start(onSamples: (@Sendable ([Float]) -> Void)? = nil) throws {
        guard !isCapturing else { return }

        let engine = AVAudioEngine()
        let input = engine.inputNode
        let inputFormat = input.inputFormat(forBus: 0)
        guard let processor = AudioTapProcessor(inputFormat: inputFormat, onSamples: onSamples) else {
            Log.audio.error("No usable audio input (format: \(inputFormat, privacy: .public))")
            throw AudioCaptureError.inputUnavailable
        }

        // `@Sendable` here is load-bearing, not decorative: this file sets
        // SWIFT_DEFAULT_ACTOR_ISOLATION: MainActor project-wide, so a plain
        // closure literal here would be *inferred* as @MainActor-isolated
        // (silently — no warning) despite AVFoundation actually invoking it
        // on Core Audio's own realtime tap thread. That mismatch compiles
        // clean but traps at runtime the moment a real audio buffer arrives
        // (`swift_task_checkIsolated`, EXC_BREAKPOINT) — only reproducible
        // with a live microphone, which no agent can test. `@Sendable`
        // forces correct nonisolated inference and fixed the crash.
        input.installTap(onBus: 0, bufferSize: 4096, format: inputFormat) { @Sendable buffer, _ in
            // Audio tap thread: convert + accumulate, then hop to the main
            // actor with the level (~12 Hz at the requested buffer size).
            let rms = processor.process(buffer)
            Task { @MainActor [weak self] in
                guard let self, isCapturing else { return }
                level = AudioLevel.smoothed(previous: level, next: AudioLevel.displayLevel(rms: rms))
            }
        }

        engine.prepare()
        try engine.start()
        self.engine = engine
        self.processor = processor
        isCapturing = true
        Log.audio.info("Audio capture started (input: \(inputFormat.sampleRate, privacy: .public) Hz)")
    }

    /// Stops the engine and returns the full 16 kHz mono recording.
    func stop() -> [Float] {
        guard isCapturing, let engine, let processor else { return [] }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        self.engine = nil
        self.processor = nil
        isCapturing = false
        level = 0

        let samples = processor.drain()
        let seconds = Double(samples.count) / AudioTapProcessor.targetSampleRate
        Log.audio.info("Capture stopped: \(seconds, format: .fixed(precision: 2), privacy: .public) s of 16 kHz audio")
        return samples
    }
}
