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
    /// While set, recovery attempts wait on it before they return a session.
    var recoveryGate: AttemptGate?
    /// Build the session before waiting on the gate, as a real start does: it
    /// is already running (and hearing) while its owner hasn't got it yet.
    var recoveryBuildsBeforeWaiting = false
    /// What macOS reports as the default input.
    var systemDefault: AudioInputDevice?
    let clock = ManualClock()
    private(set) var sessions: [FakeCaptureSession] = []
    private(set) var attempts: [MicrophoneRanking.Candidate] = []
    let monitor: AudioInputDeviceMonitor
    let service: AudioCaptureService
    let directory: URL
    let recovery: RecordingRecovery

    init(
        ranking: [RankedMicrophone],
        connected: [AudioInputDevice],
        spoolCapacity: Int = 4 << 20,
        spoolWritesWaitFor spoolGate: DispatchSemaphore? = nil
    ) throws {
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
        let recovery = RecordingRecovery(baseDirectory: directory, maxPendingBytes: spoolCapacity) { url in
            guard let file = FileRecoverySink(url: url) else { return nil }
            return spoolGate.map { GatedRecoverySink(file, gate: $0) } ?? file
        }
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
            recoverSession: { candidate, onSamples, _ in
                guard let rig = box.rig else { throw AudioCaptureError.inputUnavailable }
                return try await rig.recover(candidate, onSamples: onSamples)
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

    /// What the service asks for while a recording is under way: it can be held
    /// up by `recoveryGate`, standing in for a slow engine start.
    private func recover(
        _ candidate: MicrophoneRanking.Candidate, onSamples: @escaping @Sendable ([Float]) -> Void
    ) async throws -> FakeCaptureSession {
        attempts.append(candidate)
        if recoveryBuildsBeforeWaiting {
            let session = try build(candidate, onSamples: onSamples, recordAttempt: false)
            await recoveryGate?.wait()
            return session
        }
        if let recoveryGate {
            await recoveryGate.wait()
        }
        return try build(candidate, onSamples: onSamples, recordAttempt: false)
    }

    private func build(
        _ candidate: MicrophoneRanking.Candidate, onSamples: @escaping @Sendable ([Float]) -> Void, recordAttempt: Bool = true
    ) throws -> FakeCaptureSession {
        if recordAttempt {
            attempts.append(candidate)
        }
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

    func unplug(_ device: AudioInputDevice) async {
        connected.removeAll { $0.uid == device.uid }
        monitor.refresh()
        await settle()
    }

    func plugIn(_ device: AudioInputDevice) async {
        connected.append(device)
        monitor.refresh()
        await settle()
    }

    /// Delivers the engine's "stopped under me" notification.
    func interrupt(_ session: FakeCaptureSession) async {
        session.onInterrupted?()
        await settle()
    }

    /// Waits for a recovery in progress to finish.
    func settle() async {
        while service.isRecovering {
            await Task.yield()
        }
    }

    /// The raw spool file as it is on disk right now.
    func readSpool() throws -> [Float] {
        _ = recovery.waitUntilIdle(timeout: 2)
        guard let url = recovery.activeSpoolURLs.last else {
            throw CocoaError(.fileReadNoSuchFile)
        }
        let data = try Data(contentsOf: url)
        return data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
    }

    func changeSystemDefault(to device: AudioInputDevice?) async {
        systemDefault = device
        monitor.refresh()
        await settle()
    }

    /// Lets the retry task reach its sleep, then moves the clock past it and
    /// waits for the attempt it starts.
    func advanceRetryClock() async {
        while !clock.hasSleepers {
            await Task.yield()
        }
        let attemptsBefore = attempts.count
        clock.advance(by: .seconds(1))
        // The retry hops through the main actor before it asks for a session.
        while attempts.count == attemptsBefore {
            await Task.yield()
        }
        await settle()
    }

    /// The spool is written off the main thread; let it finish before its
    /// directory goes.
    isolated deinit {
        _ = recovery.waitUntilIdle(timeout: 2)
        try? FileManager.default.removeItem(at: directory)
    }
}

/// Holds an attempt until a test lets it go.
@MainActor final class AttemptGate {
    private var continuation: CheckedContinuation<Void, Never>?
    private var waitObservers: [CheckedContinuation<Void, Never>] = []
    private(set) var isWaiting = false

    func wait() async {
        isWaiting = true
        resumeWaitObservers()
        await withCheckedContinuation { continuation = $0 }
        isWaiting = false
    }

    /// Waits until an attempt is actually suspended in `wait()`, so a test can
    /// release it without racing the suspension.
    func waitUntilWaiting() async {
        guard !isWaiting else { return }
        await withCheckedContinuation { waitObservers.append($0) }
    }

    private func resumeWaitObservers() {
        for observer in waitObservers {
            observer.resume()
        }
        waitObservers.removeAll()
    }

    func release() {
        continuation?.resume()
        continuation = nil
    }
}

/// A spool sink whose writes wait until a test signals the gate (and, once it
/// has, pass straight through), standing in for a disk that has fallen behind.
final nonisolated class GatedRecoverySink: RecoverySink {
    private let file: any RecoverySink
    private let gate: DispatchSemaphore

    init(_ file: any RecoverySink, gate: DispatchSemaphore) {
        self.file = file
        self.gate = gate
    }

    func write(_ samples: [Float]) throws {
        gate.wait()
        gate.signal()
        try file.write(samples)
    }

    func close() {
        file.close()
    }
}
