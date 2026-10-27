import AVFoundation
@testable import EchoNode
import Foundation
import Testing

/// A session that records nothing by itself: tests push samples through its
/// real `AudioTapProcessor`, the way the engine's tap would.
@MainActor final class FakeCaptureSession: CaptureEngineSession {
    let processor: AudioTapProcessor
    let deviceUID: String?
    let deviceName: String?
    var onInterrupted: (() -> Void)?
    private(set) var isStopped = false

    init(device: AudioInputDevice?, onSamples: @escaping @Sendable ([Float]) -> Void) throws {
        let format = try #require(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false))
        processor = try #require(AudioTapProcessor(inputFormat: format, onSamples: onSamples))
        deviceUID = device?.uid
        deviceName = device?.name
    }

    func stop() {
        isStopped = true
    }

    /// Pushes `count` samples of `value` through the tap.
    func hear(_ value: Float, count: Int = 1600) throws {
        let format = try #require(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)))
        buffer.frameLength = AVAudioFrameCount(count)
        for index in 0 ..< count {
            buffer.floatChannelData?[0][index] = value * (index.isMultiple(of: 2) ? 1 : -1)
        }
        _ = processor.process(buffer)
    }
}

/// The devices the capture tests plug in and out.
extension AudioInputDevice {
    static let testBuiltIn = AudioInputDevice(id: 1, uid: "built-in", name: "MacBook Microphone", isBuiltIn: true, isVirtual: false)
    static let testUSB = AudioInputDevice(id: 2, uid: "usb", name: "Studio USB", isBuiltIn: false, isVirtual: false)
    static let testHeadset = AudioInputDevice(id: 3, uid: "headset", name: "Headset", isBuiltIn: false, isVirtual: false)
    static let testKrisp = AudioInputDevice(id: 9, uid: "krisp", name: "Krisp Microphone", isBuiltIn: false, isVirtual: true)
}

/// A capture service over a fake device list and fake engines.
@MainActor final class CaptureRig {
    var connected: [AudioInputDevice]
    var failing: Set<String> = []
    /// Nothing can start, not even the system default.
    var failsEverywhere = false
    /// What macOS reports as the default input.
    var systemDefault: AudioInputDevice?
    let clock = ManualClock()
    private(set) var sessions: [FakeCaptureSession] = []
    private(set) var attempts: [MicrophoneRanking.Candidate] = []
    let monitor: AudioInputDeviceMonitor
    let service: AudioCaptureService
    let directory: URL
    private let recovery: RecordingRecovery

    init(ranking: [RankedMicrophone], connected: [AudioInputDevice]) throws {
        self.connected = connected
        let defaults = try #require(UserDefaults(suiteName: "AudioCaptureFallbackTests-\(UUID().uuidString)"))
        let settings = SettingsStore(defaults: defaults)
        settings.microphoneRanking = ranking
        directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        // The factory and the device list both read this rig, which doesn't
        // exist yet; the closures only run after init.
        let box = Box()
        let clock = clock
        let recovery = RecordingRecovery(baseDirectory: directory)
        self.recovery = recovery
        monitor = AudioInputDeviceMonitor(
            listing: { box.rig?.connected ?? [] },
            defaultListing: { box.rig?.systemDefault }
        )
        service = AudioCaptureService(
            settings: settings,
            devices: monitor,
            makeSession: { candidate, onSamples, _ in
                try box.rig?.build(candidate, onSamples: onSamples) ?? { throw AudioCaptureError.inputUnavailable }()
            },
            recovery: recovery,
            clock: clock
        )
        box.rig = self
        monitor.refresh()
    }

    /// Weak, so the closures the monitor and the service keep don't hold the
    /// rig (and its temporary directory) alive.
    private final class Box {
        weak var rig: CaptureRig?
    }

    var live: FakeCaptureSession? {
        sessions.last { !$0.isStopped }
    }

    private func build(
        _ candidate: MicrophoneRanking.Candidate, onSamples: @escaping @Sendable ([Float]) -> Void
    ) throws -> FakeCaptureSession {
        attempts.append(candidate)
        if failsEverywhere {
            throw AudioCaptureError.inputUnavailable
        }
        let device: AudioInputDevice? = if case let .device(device) = candidate {
            device
        } else {
            nil
        }
        if let device, failing.contains(device.uid) {
            throw AudioCaptureError.inputUnavailable
        }
        let session = try FakeCaptureSession(device: device, onSamples: onSamples)
        sessions.append(session)
        return session
    }

    func unplug(_ device: AudioInputDevice) {
        connected.removeAll { $0.uid == device.uid }
        monitor.refresh()
    }

    func plugIn(_ device: AudioInputDevice) {
        connected.append(device)
        monitor.refresh()
    }

    func changeSystemDefault(to device: AudioInputDevice?) {
        systemDefault = device
        monitor.refresh()
    }

    /// Lets the retry task reach its sleep, then moves the clock past it.
    func advanceRetryClock() async {
        while !clock.hasSleepers {
            await Task.yield()
        }
        clock.advance(by: .seconds(1))
        await Task.yield()
    }

    /// The spool is written off the main thread; let it finish before its
    /// directory goes.
    isolated deinit {
        _ = recovery.waitUntilIdle(timeout: 2)
        try? FileManager.default.removeItem(at: directory)
    }
}
