import AVFoundation
@testable import EchoNode
import Foundation
import Testing

@MainActor
struct AudioCaptureFallbackTests {
    private static let builtIn = AudioInputDevice.testBuiltIn
    private static let usb = AudioInputDevice.testUSB
    private static let headset = AudioInputDevice.testHeadset

    private func ranking(_ devices: AudioInputDevice...) -> [RankedMicrophone] {
        devices.map { RankedMicrophone(uid: $0.uid, name: $0.name) } + [.systemDefault]
    }

    // MARK: - Choosing

    @Test func recordingStartsOnTheHighestRankedConnectedDevice() throws {
        let rig = try CaptureRig(ranking: ranking(Self.usb, Self.builtIn), connected: [Self.builtIn, Self.usb])
        try rig.service.start()
        #expect(rig.attempts == [.device(Self.usb)])
        #expect(rig.service.inputDeviceName == "Studio USB")
        _ = rig.service.stop()
    }

    @Test func aDeviceThatFailsToStartFallsThroughToTheNext() throws {
        let rig = try CaptureRig(ranking: ranking(Self.usb, Self.builtIn), connected: [Self.builtIn, Self.usb])
        rig.failing = ["usb"]
        try rig.service.start()
        #expect(rig.attempts == [.device(Self.usb), .device(Self.builtIn)])
        #expect(rig.service.inputDeviceName == "MacBook Microphone")
        _ = rig.service.stop()
    }

    @Test func startingFailsOnlyWhenNothingCanRecord() throws {
        let rig = try CaptureRig(ranking: ranking(Self.usb), connected: [Self.usb])
        rig.failing = ["usb"]
        // The system default is the last resort and the fake can start it.
        try rig.service.start()
        #expect(rig.attempts == [.device(Self.usb), .systemDefault])
        _ = rig.service.stop()
    }

    // MARK: - Mid-recording

    @Test func aDeviceThatDisappearsHandsOverToTheNextWithoutLosingAudio() async throws {
        let rig = try CaptureRig(ranking: ranking(Self.usb, Self.builtIn), connected: [Self.builtIn, Self.usb])
        try rig.service.start()
        let first = try #require(rig.live)
        try first.hear(0.2, count: 3200)

        await rig.unplug(Self.usb)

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

    @Test func aDeviceThatArrivesNeverInterruptsARecordingThatWorks() async throws {
        let rig = try CaptureRig(ranking: ranking(Self.usb, Self.builtIn), connected: [Self.builtIn])
        try rig.service.start()
        let first = try #require(rig.live)

        await rig.plugIn(Self.usb)

        #expect(rig.live === first)
        #expect(rig.attempts == [.device(Self.builtIn)])
        _ = rig.service.stop()
    }

    @Test func aDifferentDeviceDisappearingChangesNothing() async throws {
        let rig = try CaptureRig(ranking: ranking(Self.usb, Self.builtIn), connected: [Self.builtIn, Self.usb, Self.headset])
        try rig.service.start()
        let first = try #require(rig.live)

        await rig.unplug(Self.headset)

        #expect(rig.live === first)
        _ = rig.service.stop()
    }

    @Test func theSystemDefaultIsRebuiltWhenTheEngineIsInterrupted() async throws {
        let rig = try CaptureRig(ranking: [.systemDefault], connected: [Self.builtIn])
        try rig.service.start()
        let first = try #require(rig.live)
        try first.hear(0.2, count: 1600)

        await rig.interrupt(first)

        let second = try #require(rig.live)
        #expect(first.isStopped)
        #expect(second !== first)
        try second.hear(0.3, count: 1600)
        #expect(rig.service.stop().count == 3200)
    }

    @Test func withNothingLeftTheRecordingStaysOpenAndSaysSoThenResumesWhenADeviceReturns() async throws {
        let rig = try CaptureRig(ranking: [RankedMicrophone(uid: "usb", name: "Studio USB")], connected: [Self.usb])
        try rig.service.start()
        try #require(rig.live).hear(0.2, count: 1600)

        rig.failsEverywhere = true
        await rig.unplug(Self.usb)

        #expect(rig.live == nil)
        #expect(rig.service.isCapturing)
        #expect(rig.service.inputIsSilent)
        #expect(rig.service.inputDeviceName == nil)

        rig.failsEverywhere = false
        await rig.plugIn(Self.usb)

        let resumed = try #require(rig.live)
        #expect(!rig.service.inputIsSilent)
        #expect(rig.service.inputDeviceName == "Studio USB")
        try resumed.hear(0.5, count: 1600)
        let samples = rig.service.stop()
        #expect(samples.count == 3200)
        #expect(samples.prefix(1600).allSatisfy { abs($0) == 0.2 })
    }

    @Test func stoppingWhileNothingIsRecordingStillReturnsWhatWasCaptured() async throws {
        let rig = try CaptureRig(ranking: [RankedMicrophone(uid: "usb", name: "Studio USB")], connected: [Self.usb])
        try rig.service.start()
        try #require(rig.live).hear(0.2, count: 1600)
        rig.failsEverywhere = true
        await rig.unplug(Self.usb)

        #expect(rig.service.stop().count == 1600)
        #expect(!rig.service.isCapturing)
    }

    @Test func aSecondRecordingStartsCleanAfterASwitch() async throws {
        let rig = try CaptureRig(ranking: ranking(Self.usb, Self.builtIn), connected: [Self.builtIn, Self.usb])
        try rig.service.start()
        try #require(rig.live).hear(0.2, count: 1600)
        await rig.unplug(Self.usb)
        _ = rig.service.stop()

        await rig.plugIn(Self.usb)
        try rig.service.start()
        try #require(rig.live).hear(0.3, count: 1600)

        #expect(rig.service.stop().count == 1600)
    }
}
