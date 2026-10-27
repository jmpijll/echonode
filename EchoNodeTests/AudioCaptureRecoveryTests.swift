import AVFoundation
@testable import EchoNode
import Foundation
import Testing

@MainActor
struct AudioCaptureRecoveryTests {
    private static let builtIn = AudioInputDevice.testBuiltIn
    private static let usb = AudioInputDevice.testUSB
    private static let headset = AudioInputDevice.testHeadset

    private func ranking(_ devices: AudioInputDevice...) -> [RankedMicrophone] {
        devices.map { RankedMicrophone(uid: $0.uid, name: $0.name) } + [.systemDefault]
    }

    // MARK: - One rebuild per event

    @Test func anUnplugRebuildsOnceEvenWhenTheEngineAlsoReportsAnInterruption() throws {
        let rig = try CaptureRig(ranking: ranking(Self.usb, Self.builtIn), connected: [Self.builtIn, Self.usb])
        try rig.service.start()
        let first = try #require(rig.live)

        rig.unplug(Self.usb)
        first.onInterrupted?()

        #expect(rig.sessions.count == 2)
        #expect(rig.live?.deviceUID == "built-in")
        _ = rig.service.stop()
    }

    @Test func anInterruptionThatTheDeviceListRefreshAlreadyHandledRebuildsOnce() throws {
        let rig = try CaptureRig(ranking: ranking(Self.usb, Self.builtIn), connected: [Self.builtIn, Self.usb])
        try rig.service.start()
        let first = try #require(rig.live)

        // The list changes without anyone having refreshed it yet; the
        // interruption's own refresh is what notices.
        rig.connected.removeAll { $0.uid == "usb" }
        first.onInterrupted?()

        #expect(rig.sessions.count == 2)
        _ = rig.service.stop()
    }

    @Test func anInterruptionFromAReplacedSessionIsIgnored() throws {
        let rig = try CaptureRig(ranking: [.systemDefault], connected: [Self.builtIn])
        try rig.service.start()
        let first = try #require(rig.live)
        first.onInterrupted?()
        #expect(rig.sessions.count == 2)

        first.onInterrupted?()

        #expect(rig.sessions.count == 2)
        _ = rig.service.stop()
    }

    // MARK: - Recovery after nothing could start

    @Test func changingTheSystemDefaultAmongConnectedDevicesRetries() throws {
        let rig = try CaptureRig(ranking: [.systemDefault], connected: [Self.builtIn, Self.headset])
        rig.systemDefault = Self.headset
        try rig.service.start()
        rig.failsEverywhere = true
        try #require(rig.live).onInterrupted?()
        #expect(rig.service.inputIsSilent)
        #expect(rig.live == nil)

        rig.failsEverywhere = false
        rig.changeSystemDefault(to: Self.builtIn)

        #expect(rig.live != nil)
        #expect(!rig.service.inputIsSilent)
        _ = rig.service.stop()
    }

    @Test func aBoundedRetryFindsAMicrophoneThatBecameAvailableWithoutAnyChangeEvent() async throws {
        let rig = try CaptureRig(ranking: [.systemDefault], connected: [Self.builtIn])
        try rig.service.start()
        rig.failsEverywhere = true
        try #require(rig.live).onInterrupted?()
        #expect(rig.live == nil)

        rig.failsEverywhere = false
        await rig.advanceRetryClock()

        #expect(rig.live != nil)
        #expect(!rig.service.inputIsSilent)
        _ = rig.service.stop()
    }

    @Test func theRetriesStopAfterTheirLimitAndAStopCancelsThem() async throws {
        let rig = try CaptureRig(ranking: [.systemDefault], connected: [Self.builtIn])
        try rig.service.start()
        rig.failsEverywhere = true
        try #require(rig.live).onInterrupted?()

        for _ in 0 ..< 25 {
            await rig.advanceRetryClock()
            if !rig.clock.hasSleepers {
                break
            }
        }
        let attemptsAtTheLimit = rig.attempts.count
        #expect(attemptsAtTheLimit <= 1 + 1 + 20)
        #expect(!rig.clock.hasSleepers)

        _ = rig.service.stop()
        #expect(rig.attempts.count == attemptsAtTheLimit)
    }

    // MARK: - Virtual system default

    @Test func aRankedSystemDefaultRecordsFromAVirtualDeviceMacOSSelected() throws {
        let krisp = AudioInputDevice.testKrisp
        let rig = try CaptureRig(ranking: [.systemDefault], connected: [krisp, Self.builtIn])
        rig.systemDefault = krisp
        rig.monitor.refresh()

        try rig.service.start()

        #expect(rig.attempts == [.systemDefault])
        _ = rig.service.stop()
    }

    @Test func theLastResortSystemDefaultIsNotUsedWhenItIsAnUnrankedVirtualDevice() throws {
        let krisp = AudioInputDevice.testKrisp
        let rig = try CaptureRig(
            ranking: [RankedMicrophone(uid: Self.usb.uid, name: Self.usb.name)], connected: [krisp, Self.builtIn]
        )
        rig.systemDefault = krisp
        rig.monitor.refresh()

        try rig.service.start()

        #expect(rig.attempts == [.device(Self.builtIn)])
        _ = rig.service.stop()
    }

    @Test func startingFailsWhenOnlyAnUnrankedVirtualDeviceIsLeft() throws {
        let krisp = AudioInputDevice.testKrisp
        let rig = try CaptureRig(ranking: [RankedMicrophone(uid: Self.usb.uid, name: Self.usb.name)], connected: [krisp])
        rig.systemDefault = krisp
        rig.monitor.refresh()

        #expect(throws: AudioCaptureError.self) { try rig.service.start() }
        #expect(rig.attempts.isEmpty)
        #expect(!rig.service.isCapturing)
    }

    // MARK: - Test support

    @Test func aFinishedRigIsReleasedAndRemovesItsDirectory() throws {
        var directory: URL?
        do {
            let rig = try CaptureRig(ranking: [.systemDefault], connected: [Self.builtIn])
            directory = rig.directory
            try rig.service.start()
            try #require(rig.live).hear(0.2)
            _ = rig.service.stop()
        }
        let path = try #require(directory).path
        #expect(!FileManager.default.fileExists(atPath: path))
    }
}
