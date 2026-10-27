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
/// A fresh engine is built per session so device changes between dictations
/// are picked up, from the highest-ranked connected microphone
/// (`SettingsStore.microphoneRanking`). If that microphone disappears while
/// recording, the engine is rebuilt on the next one and capture carries on: the
/// audio so far is kept, with a gap only as long as the switch takes. `level`
/// is a smoothed 0…1 meter value published on the main actor for the
/// recording HUD.
@MainActor @Observable final class AudioCaptureService {
    private(set) var isCapturing = false
    private(set) var level: Float = 0
    /// True once the first second of the recording was digital silence and no
    /// signal has arrived since — see `SilentInputDetector`. Also set while no
    /// microphone at all could be started.
    private(set) var inputIsSilent = false
    /// The microphone this recording is using, for the silence warning.
    private(set) var inputDeviceName: String?

    /// The connected input devices; shared with the Microphone settings.
    @ObservationIgnored let devices: AudioInputDeviceMonitor

    private var session: (any CaptureEngineSession)?
    private var processor: AudioTapProcessor?
    /// Samples from sessions that were replaced mid-recording, oldest first.
    private var carriedSamples: [Float] = []
    /// What every session of this recording feeds: the caller's live consumer
    /// plus the crash-recovery spool.
    private var sampleSink: (@Sendable ([Float]) -> Void)?
    private let settings: SettingsStore
    private let makeSession: CaptureSessionFactory
    /// Looks again for a microphone while a recording has none, a bounded
    /// number of times; a device-list or default-input change also retries.
    private let retryTimer: AutoStopTimer
    private static let retryInterval = Duration.seconds(1)
    private static let maximumRetries = 20
    /// Crash-recovery spool — see `RecordingRecovery`'s doc comment.
    private let recovery: RecordingRecovery

    /// - Parameters:
    ///   - devices: the connected input devices.
    ///   - makeSession: starts the engine on a candidate; tests substitute a fake.
    ///   - recovery: the crash-recovery spool, at its fixed app-support path by
    ///     default; tests point it at a temporary directory.
    ///   - clock: paces the retries while no microphone can start.
    init(
        settings: SettingsStore,
        devices: AudioInputDeviceMonitor = AudioInputDeviceMonitor(),
        makeSession: @escaping CaptureSessionFactory = EngineCaptureSession.make,
        recovery: RecordingRecovery = RecordingRecovery(),
        clock: any Clock<Duration> = ContinuousClock()
    ) {
        self.settings = settings
        self.devices = devices
        self.makeSession = makeSession
        self.recovery = recovery
        retryTimer = AutoStopTimer(clock: clock)
        // The backup's cleanup after a stop is queued, not awaited; give it a
        // brief, bounded chance to finish before the process exits so a quit
        // right after dictating doesn't read as a crash on next launch.
        let recovery = recovery
        _ = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: nil
        ) { _ in
            _ = recovery.waitUntilIdle(timeout: 1)
        }
        devices.onChange = { [weak self] in self?.deviceListChanged() }
    }

    /// `onSamples`: live consumer for streaming transcription —
    /// invoked with each converted 16 kHz mono chunk as it arrives, in
    /// addition to (not instead of) the normal accumulation `stop()`
    /// returns. `nil` for a non-streaming dictation, unchanged behavior.
    func start(onSamples: (@Sendable ([Float]) -> Void)? = nil) throws {
        guard !isCapturing else { return }

        // Every chunk also reaches the crash-recovery spool, on top of
        // whatever the caller itself wants (streaming) or doesn't (plain
        // dictation/Command Mode) — purely additive, same pattern as the
        // `onSamples` hook itself.
        let recovery = recovery
        sampleSink = { chunk in
            onSamples?(chunk)
            recovery.append(chunk)
        }
        carriedSamples = []
        recovery.beginSpool()
        devices.refresh()
        do {
            try openSession()
        } catch {
            // A failed start must not leave a stale spool file behind —
            // otherwise the next launch would mistake it for a genuine
            // crash-orphaned recording when nothing was ever captured.
            recovery.endSpool()
            sampleSink = nil
            throw error
        }
        isCapturing = true
        devices.beginObserving()
    }

    /// Starts a session on the best candidate that works.
    private func openSession() throws {
        guard let sampleSink else { throw AudioCaptureError.inputUnavailable }
        let publish: @Sendable (Float, Bool, AudioTapProcessor) -> Void = { [weak self] rms, silent, processor in
            Task { @MainActor in
                self?.publishMeter(rms: rms, inputIsSilent: silent, from: processor)
            }
        }
        var failure: Error = AudioCaptureError.inputUnavailable
        let candidates = MicrophoneRanking.candidates(
            ranking: settings.microphoneRanking, devices: devices.devices, systemDefault: devices.systemDefault
        )
        for candidate in candidates {
            do {
                let session = try makeSession(candidate, sampleSink, publish)
                session.onInterrupted = { [weak self, weak session] in
                    guard let session else { return }
                    self?.inputInterrupted(session)
                }
                self.session = session
                beginMetering(session.processor)
                inputDeviceName = session.deviceName
                return
            } catch {
                Log.audio.error("Could not record from a candidate microphone: \(error.localizedDescription, privacy: .public)")
                failure = error
            }
        }
        throw failure
    }

    /// The device list or the default input changed during a recording: move
    /// off a microphone that is gone, or look again if nothing could be started
    /// earlier. A device that merely arrived, even a higher-ranked one, never
    /// interrupts a recording that is working.
    private func deviceListChanged() {
        guard isCapturing else { return }
        guard let session else {
            replaceSession()
            return
        }
        if let uid = session.deviceUID, !devices.devices.contains(where: { $0.uid == uid }) {
            replaceSession()
        }
    }

    /// The engine stopped on its own, e.g. the default device changed. A
    /// notification from a session that has since been replaced, or one the
    /// refresh below already acted on, changes nothing.
    private func inputInterrupted(_ interrupted: any CaptureEngineSession) {
        guard isCapturing, session === interrupted else { return }
        devices.refresh()
        guard session === interrupted else { return }
        replaceSession()
    }

    private func replaceSession(attempt: Int = 0) {
        retryTimer.cancel()
        if let old = session {
            // Stopping hands the resampler's last samples to the sink first.
            old.stop()
            carriedSamples.append(contentsOf: old.processor.drain())
            session = nil
            endMetering()
        }
        do {
            try openSession()
            Log.audio.info("Recording moved to another microphone")
        } catch {
            // Nothing can record right now. The recording stays open so a
            // microphone that returns picks it up again, and the HUD says why
            // nothing is happening.
            Log.audio.error("No microphone available mid-recording: \(error.localizedDescription, privacy: .public)")
            inputDeviceName = nil
            inputIsSilent = true
            scheduleRetry(after: attempt)
        }
    }

    private func scheduleRetry(after attempt: Int) {
        guard attempt < Self.maximumRetries else { return }
        retryTimer.schedule(after: Self.retryInterval) { [weak self] in
            guard let self, isCapturing, session == nil else { return }
            devices.refresh()
            guard session == nil else { return }
            replaceSession(attempt: attempt + 1)
        }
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
        guard isCapturing else { return [] }
        retryTimer.cancel()
        devices.endObserving()
        let last = session
        last?.stop()
        session = nil
        endMetering()
        isCapturing = false
        sampleSink = nil
        // A normal end (whatever the outcome) means the crash-recovery
        // backup is no longer needed — it only matters if the process
        // dies before ever reaching this line.
        recovery.endSpool()

        let samples: [Float] = if let tail = last?.processor.drain() {
            carriedSamples.isEmpty ? tail : carriedSamples + tail
        } else {
            carriedSamples
        }
        carriedSamples = []
        let seconds = Double(samples.count) / AudioTapProcessor.targetSampleRate
        Log.audio.info("Capture stopped: \(seconds, format: .fixed(precision: 2), privacy: .public) s of 16 kHz audio")
        return samples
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
