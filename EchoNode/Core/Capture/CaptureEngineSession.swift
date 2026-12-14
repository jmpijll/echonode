import AudioToolbox
import AVFoundation

/// One running microphone input: an engine with its tap, converting to the
/// 16 kHz mono samples everything downstream expects. `AudioCaptureService`
/// owns at most one at a time and replaces it when the device it records from
/// goes away. A protocol so the replacement logic can be tested without audio
/// hardware.
@MainActor protocol CaptureEngineSession: AnyObject {
    /// Accumulates this session's samples; the service collects them on a switch.
    var processor: AudioTapProcessor { get }
    /// The forced device's UID, or `nil` while following the system default.
    var deviceUID: String? { get }
    /// The microphone's name, when it could be determined.
    var deviceName: String? { get }
    /// Set by the owner; called when the input stopped without being asked to
    /// (the device vanished, or the system changed the route under it).
    var onInterrupted: (() -> Void)? { get set }
    /// Stops the input and delivers the converter's final samples.
    func stop()
}

/// Builds a session for one candidate. `onSamples` receives every converted
/// chunk; `onReading` receives the level and silence state after every tap
/// buffer, from the audio thread.
typealias CaptureSessionFactory = @MainActor (
    MicrophoneRanking.Candidate,
    _ onSamples: @escaping @Sendable ([Float]) -> Void,
    _ onReading: @escaping @Sendable (Float, Bool, AudioTapProcessor) -> Void
) throws -> any CaptureEngineSession

/// Builds a session while a recording is already running (after its microphone
/// went away). Asynchronous so the recording's owner stays responsive to stop,
/// cancel and the safety deadline for as long as an attempt takes; the real one
/// still creates the engine on the main actor, so a single stalled Core Audio
/// call blocks it just as the first start does.
typealias CaptureSessionRecoverer = @MainActor (
    MicrophoneRanking.Candidate,
    _ onSamples: @escaping @Sendable ([Float]) -> Void,
    _ onReading: @escaping @Sendable (Float, Bool, AudioTapProcessor) -> Void
) async throws -> any CaptureEngineSession

/// The `AVAudioEngine` implementation.
@MainActor final class EngineCaptureSession: CaptureEngineSession {
    let processor: AudioTapProcessor
    let deviceUID: String?
    let deviceName: String?
    var onInterrupted: (() -> Void)?

    private let engine: AVAudioEngine
    private var configurationObserver: NSObjectProtocol?

    static func make(
        _ candidate: MicrophoneRanking.Candidate,
        onSamples: @escaping @Sendable ([Float]) -> Void,
        onReading: @escaping @Sendable (Float, Bool, AudioTapProcessor) -> Void
    ) throws -> any CaptureEngineSession {
        try EngineCaptureSession(candidate, onSamples: onSamples, onReading: onReading)
    }

    private init(
        _ candidate: MicrophoneRanking.Candidate,
        onSamples: @escaping @Sendable ([Float]) -> Void,
        onReading: @escaping @Sendable (Float, Bool, AudioTapProcessor) -> Void
    ) throws {
        let engine = AVAudioEngine()
        // Must happen before reading `inputFormat` below — switching devices
        // can change the native sample rate/channel count, and the tap needs
        // to convert from whatever device actually ends up capturing.
        let chosen: AudioInputDevice?
        switch candidate {
        case let .device(device):
            // A device that vanished since it was listed must fail here, so the
            // next candidate is tried; otherwise the engine would record from
            // the system default while reporting this device.
            try Self.setInputDevice(device.id, on: engine)
            chosen = device
        case .systemDefault:
            chosen = nil
        }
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
            // Audio tap thread: convert + accumulate, then report the level
            // (~12 Hz at the requested buffer size).
            onReading(processor.process(buffer), processor.inputIsSilent, processor)
        }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            throw error
        }

        self.engine = engine
        self.processor = processor
        deviceUID = chosen?.uid
        deviceName = (chosen ?? AudioInputDeviceDirectory.systemDefaultDevice())?.name
        Log.audio.info("Audio capture started (input: \(inputFormat.sampleRate, privacy: .public) Hz)")

        // The system stops the engine when the route changes under it (the
        // default device changed, the device's format changed or it was
        // unplugged); a running engine means the change didn't concern us.
        configurationObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self, !engine.isRunning else { return }
                self.onInterrupted?()
            }
        }
    }

    func stop() {
        if let configurationObserver {
            NotificationCenter.default.removeObserver(configurationObserver)
            self.configurationObserver = nil
        }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        // Removing the tap stops new callbacks but does not wait for one that
        // already entered. `AudioTapProcessor.finish()` drains that callback
        // through its gate (append + `onSamples` included) before flushing the
        // resampler's tail.
        processor.finish()
    }

    /// Redirects an `AVAudioEngine`'s input away from the system default via
    /// the input node's underlying `AudioUnit` — `AVAudioEngine` itself has
    /// no higher-level API for this on macOS.
    private static func setInputDevice(_ deviceID: AudioDeviceID, on engine: AVAudioEngine) throws {
        guard let audioUnit = engine.inputNode.audioUnit else {
            Log.audio.error("Could not get the input node's AudioUnit to set a preferred device")
            throw AudioCaptureError.inputUnavailable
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
            throw AudioCaptureError.inputUnavailable
        }
    }
}
