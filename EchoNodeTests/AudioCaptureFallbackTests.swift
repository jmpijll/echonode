import AVFoundation
@testable import EchoNode
import Foundation
import Testing

/// A session that records nothing by itself: tests push samples through its
/// real `AudioTapProcessor`, the way the engine's tap would.
@MainActor private final class FakeCaptureSession: CaptureEngineSession {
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

@MainActor
struct AudioCaptureFallbackTests {
    private static let builtIn = AudioInputDevice(id: 1, uid: "built-in", name: "MacBook Microphone", isBuiltIn: true, isVirtual: false)
    private static let usb = AudioInputDevice(id: 2, uid: "usb", name: "Studio USB", isBuiltIn: false, isVirtual: false)
    private static let headset = AudioInputDevice(id: 3, uid: "headset", name: "Headset", isBuiltIn: false, isVirtual: false)

    /// A capture service over a fake device list and fake engines.
    @MainActor private final class Rig {
        var connected: [AudioInputDevice]
        var failing: Set<String> = []
        /// Nothing can start, not even the system default.
        var failsEverywhere = false
        private(set) var sessions: [FakeCaptureSession] = []
        private(set) var attempts: [MicrophoneRanking.Candidate] = []
        let monitor: AudioInputDeviceMonitor
        let service: AudioCaptureService
        let directory: URL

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
            monitor = AudioInputDeviceMonitor(listing: { box.rig?.connected ?? [] })
            service = AudioCaptureService(
                settings: settings,
                devices: monitor,
                makeSession: { candidate, onSamples, _ in
                    try box.rig?.build(candidate, onSamples: onSamples) ?? { throw AudioCaptureError.inputUnavailable }()
                },
                recovery: RecordingRecovery(baseDirectory: directory)
            )
            box.rig = self
            monitor.refresh()
        }

        private final class Box {
            var rig: Rig?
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

        deinit {
            try? FileManager.default.removeItem(at: directory)
        }
    }

    private func ranking(_ devices: AudioInputDevice...) -> [RankedMicrophone] {
        devices.map { RankedMicrophone(uid: $0.uid, name: $0.name) } + [.systemDefault]
    }

    // MARK: - Choosing

    @Test func recordingStartsOnTheHighestRankedConnectedDevice() throws {
        let rig = try Rig(ranking: ranking(Self.usb, Self.builtIn), connected: [Self.builtIn, Self.usb])
        try rig.service.start()
        #expect(rig.attempts == [.device(Self.usb)])
        #expect(rig.service.inputDeviceName == "Studio USB")
        _ = rig.service.stop()
    }

    @Test func aDeviceThatFailsToStartFallsThroughToTheNext() throws {
        let rig = try Rig(ranking: ranking(Self.usb, Self.builtIn), connected: [Self.builtIn, Self.usb])
        rig.failing = ["usb"]
        try rig.service.start()
        #expect(rig.attempts == [.device(Self.usb), .device(Self.builtIn)])
        #expect(rig.service.inputDeviceName == "MacBook Microphone")
        _ = rig.service.stop()
    }

    @Test func startingFailsOnlyWhenNothingCanRecord() throws {
        let rig = try Rig(ranking: ranking(Self.usb), connected: [Self.usb])
        rig.failing = ["usb"]
        // The system default is the last resort and the fake can start it.
        try rig.service.start()
        #expect(rig.attempts == [.device(Self.usb), .systemDefault])
        _ = rig.service.stop()
    }

    // MARK: - Mid-recording

    @Test func aDeviceThatDisappearsHandsOverToTheNextWithoutLosingAudio() throws {
        let rig = try Rig(ranking: ranking(Self.usb, Self.builtIn), connected: [Self.builtIn, Self.usb])
        try rig.service.start()
        let first = try #require(rig.live)
        try first.hear(0.2, count: 3200)

        rig.unplug(Self.usb)

        let second = try #require(rig.live)
        #expect(first.isStopped)
        #expect(second !== first)
        #expect(second.deviceUID == "built-in")
        #expect(rig.service.inputDeviceName == "MacBook Microphone")
        #expect(!rig.service.inputIsSilent)
        try second.hear(0.4, count: 1600)

        let samples = rig.service.stop()
        #expect(samples.count == 4800)
        #expect(samples.prefix(3200).allSatisfy { abs($0) == 0.2 })
        #expect(samples.suffix(1600).allSatisfy { abs($0) == 0.4 })
    }

    @Test func aDeviceThatArrivesNeverInterruptsARecordingThatWorks() throws {
        let rig = try Rig(ranking: ranking(Self.usb, Self.builtIn), connected: [Self.builtIn])
        try rig.service.start()
        let first = try #require(rig.live)

        rig.plugIn(Self.usb)

        #expect(rig.live === first)
        #expect(rig.attempts == [.device(Self.builtIn)])
        _ = rig.service.stop()
    }

    @Test func aDifferentDeviceDisappearingChangesNothing() throws {
        let rig = try Rig(ranking: ranking(Self.usb, Self.builtIn), connected: [Self.builtIn, Self.usb, Self.headset])
        try rig.service.start()
        let first = try #require(rig.live)

        rig.unplug(Self.headset)

        #expect(rig.live === first)
        _ = rig.service.stop()
    }

    @Test func theSystemDefaultIsRebuiltWhenTheEngineIsInterrupted() throws {
        let rig = try Rig(ranking: [.systemDefault], connected: [Self.builtIn])
        try rig.service.start()
        let first = try #require(rig.live)
        try first.hear(0.2, count: 1600)

        first.onInterrupted?()

        let second = try #require(rig.live)
        #expect(first.isStopped)
        #expect(second !== first)
        try second.hear(0.3, count: 1600)
        #expect(rig.service.stop().count == 3200)
    }

    @Test func withNothingLeftTheRecordingStaysOpenAndSaysSoThenResumesWhenADeviceReturns() throws {
        let rig = try Rig(ranking: [RankedMicrophone(uid: "usb", name: "Studio USB")], connected: [Self.usb])
        try rig.service.start()
        try #require(rig.live).hear(0.2, count: 1600)

        rig.failsEverywhere = true
        rig.unplug(Self.usb)

        #expect(rig.live == nil)
        #expect(rig.service.isCapturing)
        #expect(rig.service.inputIsSilent)
        #expect(rig.service.inputDeviceName == nil)

        rig.failsEverywhere = false
        rig.plugIn(Self.usb)

        let resumed = try #require(rig.live)
        #expect(!rig.service.inputIsSilent)
        #expect(rig.service.inputDeviceName == "Studio USB")
        try resumed.hear(0.5, count: 1600)
        let samples = rig.service.stop()
        #expect(samples.count == 3200)
        #expect(samples.prefix(1600).allSatisfy { abs($0) == 0.2 })
    }

    @Test func stoppingWhileNothingIsRecordingStillReturnsWhatWasCaptured() throws {
        let rig = try Rig(ranking: [RankedMicrophone(uid: "usb", name: "Studio USB")], connected: [Self.usb])
        try rig.service.start()
        try #require(rig.live).hear(0.2, count: 1600)
        rig.failsEverywhere = true
        rig.unplug(Self.usb)

        #expect(rig.service.stop().count == 1600)
        #expect(!rig.service.isCapturing)
    }

    @Test func aSecondRecordingStartsCleanAfterASwitch() throws {
        let rig = try Rig(ranking: ranking(Self.usb, Self.builtIn), connected: [Self.builtIn, Self.usb])
        try rig.service.start()
        try #require(rig.live).hear(0.2, count: 1600)
        rig.unplug(Self.usb)
        _ = rig.service.stop()

        rig.plugIn(Self.usb)
        try rig.service.start()
        try #require(rig.live).hear(0.3, count: 1600)

        #expect(rig.service.stop().count == 1600)
    }
}
