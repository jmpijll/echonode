import AVFoundation
@testable import EchoNode
import Foundation
import Synchronization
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

    @Test func anUnplugRebuildsOnceEvenWhenTheEngineAlsoReportsAnInterruption() async throws {
        let rig = try CaptureRig(ranking: ranking(Self.usb, Self.builtIn), connected: [Self.builtIn, Self.usb])
        try rig.service.start()
        let first = try #require(rig.live)

        await rig.unplug(Self.usb)
        await rig.interrupt(first)

        #expect(rig.sessions.count == 2)
        #expect(rig.live?.deviceUID == "built-in")
        _ = rig.service.stop()
    }

    @Test func anInterruptionThatTheDeviceListRefreshAlreadyHandledRebuildsOnce() async throws {
        let rig = try CaptureRig(ranking: ranking(Self.usb, Self.builtIn), connected: [Self.builtIn, Self.usb])
        try rig.service.start()
        let first = try #require(rig.live)

        // The list changes without anyone having refreshed it yet; the
        // interruption's own refresh is what notices.
        rig.connected.removeAll { $0.uid == "usb" }
        await rig.interrupt(first)

        #expect(rig.sessions.count == 2)
        _ = rig.service.stop()
    }

    @Test func anInterruptionFromAReplacedSessionIsIgnored() async throws {
        let rig = try CaptureRig(ranking: [.systemDefault], connected: [Self.builtIn])
        try rig.service.start()
        let first = try #require(rig.live)
        await rig.interrupt(first)
        #expect(rig.sessions.count == 2)

        await rig.interrupt(first)

        #expect(rig.sessions.count == 2)
        _ = rig.service.stop()
    }

    // MARK: - Recovery after nothing could start

    @Test func changingTheSystemDefaultAmongConnectedDevicesRetries() async throws {
        let rig = try CaptureRig(ranking: [.systemDefault], connected: [Self.builtIn, Self.headset])
        rig.systemDefault = Self.headset
        try rig.service.start()
        rig.failsEverywhere = true
        try await rig.interrupt(#require(rig.live))
        #expect(rig.service.inputIsSilent)
        #expect(rig.live == nil)

        rig.failsEverywhere = false
        await rig.changeSystemDefault(to: Self.builtIn)

        #expect(rig.live != nil)
        #expect(!rig.service.inputIsSilent)
        _ = rig.service.stop()
    }

    @Test func aBoundedRetryFindsAMicrophoneThatBecameAvailableWithoutAnyChangeEvent() async throws {
        let rig = try CaptureRig(ranking: [.systemDefault], connected: [Self.builtIn])
        try rig.service.start()
        rig.failsEverywhere = true
        try await rig.interrupt(#require(rig.live))
        #expect(rig.live == nil)

        rig.failsEverywhere = false
        await rig.advanceRetryClock()

        #expect(rig.live != nil)
        #expect(!rig.service.inputIsSilent)
        _ = rig.service.stop()
    }

    @Test func theRetriesRunTheirFullSequenceThenStopAndAStopCancelsThem() async throws {
        let rig = try CaptureRig(ranking: [.systemDefault], connected: [Self.builtIn])
        try rig.service.start()
        rig.failsEverywhere = true
        try await rig.interrupt(#require(rig.live))
        // One start, then the recovery's first round: two candidates each
        // (System Default, then the built-in as a real-device fallback).
        #expect(rig.attempts.count == 1 + 2)

        // Every retry waits on the timer, which only exists once the task that
        // registers it has run, so each round is waited for explicitly.
        for round in 1 ... 20 {
            await rig.advanceRetryClock()
            #expect(rig.attempts.count == 1 + 2 + 2 * round, "retry \(round) tried both candidates")
        }
        #expect(rig.attempts.count == 43)

        // No further timer is armed once the limit is reached.
        for _ in 0 ..< 100 {
            await Task.yield()
        }
        #expect(!rig.clock.hasSleepers)
        #expect(rig.attempts.count == 43)

        _ = rig.service.stop()
        #expect(rig.attempts.count == 43)
    }

    @Test func aStopWhileARetryIsWaitingCancelsIt() async throws {
        let rig = try CaptureRig(ranking: [.systemDefault], connected: [Self.builtIn])
        try rig.service.start()
        rig.failsEverywhere = true
        try await rig.interrupt(#require(rig.live))
        while !rig.clock.hasSleepers {
            await Task.yield()
        }
        let attempts = rig.attempts.count

        _ = rig.service.stop()
        rig.clock.advance(by: .seconds(5))
        for _ in 0 ..< 50 {
            await Task.yield()
        }

        #expect(rig.attempts.count == attempts)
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

    // MARK: - A failing ranked device can't hide the fallbacks

    @Test func aListedRankedDeviceThatFailsFallsToTheBuiltInEvenWithAVirtualSystemDefault() throws {
        let krisp = AudioInputDevice.testKrisp
        let rig = try CaptureRig(
            ranking: [RankedMicrophone(uid: Self.usb.uid, name: Self.usb.name)], connected: [Self.usb, krisp, Self.builtIn]
        )
        rig.systemDefault = krisp
        rig.monitor.refresh()
        rig.failing = ["usb"]

        try rig.service.start()

        #expect(rig.attempts == [.device(Self.usb), .device(Self.builtIn)])
        #expect(rig.service.inputDeviceName == "MacBook Microphone")
        _ = rig.service.stop()
    }

    @Test func recoveryAlsoReachesTheBuiltInWhenARankedDeviceIsListedButFails() async throws {
        let krisp = AudioInputDevice.testKrisp
        let rig = try CaptureRig(
            ranking: [RankedMicrophone(uid: Self.usb.uid, name: Self.usb.name)],
            connected: [Self.usb, Self.headset, krisp, Self.builtIn]
        )
        rig.systemDefault = krisp
        rig.monitor.refresh()
        try rig.service.start()
        rig.failing = ["usb"]

        try await rig.interrupt(#require(rig.live))

        #expect(rig.live?.deviceUID == "built-in")
        #expect(!rig.service.inputIsSilent)
        _ = rig.service.stop()
    }

    // MARK: - Recovery never holds anything up

    @Test func stopAndTheSafetyDeadlineRunWhileAnAttemptIsStillStartingAndItsSessionIsDiscarded() async throws {
        let rig = try CaptureRig(ranking: ranking(Self.usb, Self.builtIn), connected: [Self.builtIn, Self.usb])
        let streamed = Mutex<[Float]>([])
        try rig.service.start { chunk in streamed.withLock { $0.append(contentsOf: chunk) } }
        try #require(rig.live).hear(0.2, count: 3200)

        // The next microphone takes a long time to come up.
        let gate = AttemptGate()
        rig.recoveryGate = gate
        rig.connected.removeAll { $0.uid == "usb" }
        rig.monitor.refresh()
        while !gate.isWaiting {
            await Task.yield()
        }

        // The recording's safety deadline fires while that attempt is pending;
        // like the coordinators', it stops the recording.
        let safetyClock = ManualClock()
        let safety = AutoStopTimer(clock: safetyClock)
        var captured: [Float]?
        safety.schedule(after: .seconds(1.1)) { captured = rig.service.stop() }
        while !safetyClock.hasSleepers {
            await Task.yield()
        }
        safetyClock.advance(by: .seconds(1.1))
        while captured == nil {
            await Task.yield()
        }

        #expect(captured?.count == 3200)
        #expect(!rig.service.isCapturing)
        #expect(!rig.service.isRecovering)

        // The late attempt finally comes up: its session is thrown away and
        // nothing it hears reaches the recording's consumers.
        let delivered = streamed.withLock { $0.count }
        gate.release()
        while rig.sessions.count < 2 {
            await Task.yield()
        }
        let late = try #require(rig.sessions.last)
        await Task.yield()
        #expect(late.isStopped)
        #expect(rig.live == nil)
        try late.hear(0.9, count: 1600)
        #expect(streamed.withLock { $0.count } == delivered)
        #expect(rig.attempts.count == 2, "no further candidate was tried once the recording was over")
    }

    @Test func aStopDuringAnAttemptNeverWaitsForIt() async throws {
        let rig = try CaptureRig(ranking: ranking(Self.usb, Self.builtIn), connected: [Self.builtIn, Self.usb])
        try rig.service.start()
        try #require(rig.live).hear(0.2, count: 1600)
        let gate = AttemptGate()
        rig.recoveryGate = gate
        rig.connected.removeAll { $0.uid == "usb" }
        rig.monitor.refresh()
        while !gate.isWaiting {
            await Task.yield()
        }

        let samples = rig.service.stop()

        #expect(samples.count == 1600)
        gate.release()
        await Task.yield()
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
