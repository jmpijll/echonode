import AppKit
import AudioToolbox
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
    /// True once the first second of the recording was digital silence and no
    /// signal has arrived since — see `SilentInputDetector`.
    private(set) var inputIsSilent = false
    /// The microphone this recording is using, for the silence warning.
    private(set) var inputDeviceName: String?

    private var engine: AVAudioEngine?
    private var processor: AudioTapProcessor?
    private let settings: SettingsStore
    /// Crash-recovery spool — see `RecordingRecovery`'s doc comment.
    /// Owned here (not injected) since it has no dependency beyond a fixed
    /// file path, the same reasoning `AudioTapProcessor` is built fresh
    /// per-session internally rather than injected.
    private let recovery = RecordingRecovery()

    init(settings: SettingsStore) {
        self.settings = settings
        // The backup's cleanup after a stop is queued, not awaited; give it a
        // brief, bounded chance to finish before the process exits so a quit
        // right after dictating doesn't read as a crash on next launch.
        let recovery = recovery
        _ = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: nil
        ) { _ in
            _ = recovery.waitUntilIdle(timeout: 1)
        }
    }

    /// `onSamples`: live consumer for streaming transcription —
    /// invoked with each converted 16 kHz mono chunk as it arrives, in
    /// addition to (not instead of) the normal accumulation `stop()`
    /// returns. `nil` for a non-streaming dictation, unchanged behavior.
    func start(onSamples: (@Sendable ([Float]) -> Void)? = nil) throws {
        guard !isCapturing else { return }

        let engine = AVAudioEngine()
        // Must happen before reading `inputFormat` below — switching devices
        // can change the native sample rate/channel count, and the tap needs
        // to convert from whatever device actually ends up capturing.
        let chosenDevice = Self.resolvedInputDevice(settings: settings)
        if let chosenDevice {
            Self.setInputDevice(chosenDevice.id, on: engine)
        }
        let input = engine.inputNode
        let inputFormat = input.inputFormat(forBus: 0)
        // Every chunk also reaches the crash-recovery spool, on top of
        // whatever the caller itself wants (streaming) or doesn't (plain
        // dictation/Command Mode) — purely additive, same pattern as the
        // `onSamples` hook itself.
        let recovery = recovery
        let combinedOnSamples: @Sendable ([Float]) -> Void = { chunk in
            onSamples?(chunk)
            recovery.append(chunk)
        }
        guard let processor = AudioTapProcessor(inputFormat: inputFormat, onSamples: combinedOnSamples) else {
            Log.audio.error("No usable audio input (format: \(inputFormat, privacy: .public))")
            throw AudioCaptureError.inputUnavailable
        }
        recovery.beginSpool()

        // `@Sendable` here is load-bearing, not decorative: this file sets
        // SWIFT_DEFAULT_ACTOR_ISOLATION: MainActor project-wide, so a plain
        // closure literal here would be *inferred* as @MainActor-isolated
        // (silently — no warning) despite AVFoundation actually invoking it
        // on Core Audio's own realtime tap thread. That mismatch compiles
        // clean but traps at runtime the moment a real audio buffer arrives
        // (`swift_task_checkIsolated`, EXC_BREAKPOINT) — only reproducible
        // with a live microphone, which no agent can test. `@Sendable`
        // forces correct nonisolated inference and fixed the crash.
        input.installTap(onBus: 0, bufferSize: 4096, format: inputFormat) { @Sendable [weak self] buffer, _ in
            // Audio tap thread: convert + accumulate, then hop to the main
            // actor with the level (~12 Hz at the requested buffer size).
            let rms = processor.process(buffer)
            let silent = processor.inputIsSilent
            Task { @MainActor [weak self] in
                self?.publishMeter(rms: rms, inputIsSilent: silent, from: processor)
            }
        }

        engine.prepare()
        do {
            try engine.start()
        } catch {
            // A failed start must not leave a stale spool file behind —
            // otherwise the next launch would mistake it for a genuine
            // crash-orphaned recording when nothing was ever captured.
            recovery.endSpool()
            throw error
        }
        self.engine = engine
        beginMetering(processor)
        isCapturing = true
        inputDeviceName = (chosenDevice ?? AudioInputDeviceDirectory.systemDefaultDevice())?.name
        Log.audio.info("Audio capture started (input: \(inputFormat.sampleRate, privacy: .public) Hz)")
    }

    /// Makes `processor` the session whose readings `publishMeter` accepts.
    func beginMetering(_ processor: AudioTapProcessor) {
        self.processor = processor
        inputIsSilent = false
    }

    /// Applies one tap buffer's reading. A reading is dropped unless `processor`
    /// is the live session's: the hop from the tap thread is asynchronous, so a
    /// cancelled recording's last readings can arrive after the next one began.
    func publishMeter(rms: Float, inputIsSilent silent: Bool, from processor: AudioTapProcessor) {
        guard self.processor === processor else { return }
        level = AudioLevel.smoothed(previous: level, next: AudioLevel.displayLevel(rms: rms))
        if inputIsSilent != silent {
            inputIsSilent = silent
        }
    }

    func endMetering() {
        processor = nil
        level = 0
        inputIsSilent = false
    }

    /// Stops the engine and returns the full 16 kHz mono recording.
    func stop() -> [Float] {
        guard isCapturing, let engine, let processor else { return [] }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        self.engine = nil
        endMetering()
        isCapturing = false
        // A normal end (whatever the outcome) means the crash-recovery
        // backup is no longer needed — it only matters if the process
        // dies before ever reaching this line.
        recovery.endSpool()

        let samples = processor.drain()
        let seconds = Double(samples.count) / AudioTapProcessor.targetSampleRate
        Log.audio.info("Capture stopped: \(seconds, format: .fixed(precision: 2), privacy: .public) s of 16 kHz audio")
        return samples
    }

    /// Resolves which device (if any) capture should be forced onto.
    /// `nil` means "leave it alone" — today's exact existing behavior, the
    /// case for every user who hasn't touched either setting.
    private static func resolvedInputDevice(settings: SettingsStore) -> AudioInputDevice? {
        if let uid = settings.preferredInputDeviceUID {
            // An explicit choice takes priority — but only while that device
            // is actually still connected. A stale, no-longer-present UID
            // falls back to the system default rather than guessing further,
            // the same reasoning `WhisperKitTranscriptionEngine`'s persisted
            // model directory uses elsewhere in this codebase.
            return AudioInputDeviceDirectory.device(forUID: uid)
        }
        guard settings.preferBuiltInMicrophone else { return nil }
        return AudioInputDeviceDirectory.builtInDevice()
    }

    /// Redirects an `AVAudioEngine`'s input away from the system default via
    /// the input node's underlying `AudioUnit` — `AVAudioEngine` itself has
    /// no higher-level API for this on macOS. Must run before `inputFormat`
    /// is read and before `engine.prepare()`, since the newly selected
    /// device's native format can differ from the previous default's.
    private static func setInputDevice(_ deviceID: AudioDeviceID, on engine: AVAudioEngine) {
        guard let audioUnit = engine.inputNode.audioUnit else {
            Log.audio.error("Could not get the input node's AudioUnit to set a preferred device")
            return
        }
        var mutableDeviceID = deviceID
        let status = AudioUnitSetProperty(
            audioUnit,
            kAudioOutputUnitProperty_CurrentDevice,
            kAudioUnitScope_Global,
            0,
            &mutableDeviceID,
            UInt32(MemoryLayout<AudioDeviceID>.size)
        )
        if status != noErr {
            Log.audio.error("Failed to set preferred input device: OSStatus \(status, privacy: .public)")
        }
    }
}

#if DEBUG
    extension AudioCaptureService {
        /// Lets the screenshot run drive the HUD's level meter without a microphone.
        func setLevelForScreenshot(_ value: Float) {
            level = value
        }

        /// Lets the screenshot run show the pill's "no sound" warning without a silent microphone.
        func setSilentInputForScreenshot(_ isSilent: Bool, deviceName: String?) {
            inputIsSilent = isSilent
            inputDeviceName = deviceName
        }
    }
#endif
