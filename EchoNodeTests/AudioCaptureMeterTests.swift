import AVFoundation
@testable import EchoNode
import Foundation
import Testing

/// The tap thread hands readings to the main actor asynchronously, so a
/// reading can land after the recording it belongs to has ended.
@MainActor
struct AudioCaptureMeterTests {
    private struct Recordings {
        let service: AudioCaptureService
        let first: AudioTapProcessor
        let second: AudioTapProcessor
    }

    private func makeRecordings() throws -> Recordings {
        let defaults = try #require(UserDefaults(suiteName: "AudioCaptureMeterTests-\(UUID().uuidString)"))
        let service = AudioCaptureService(settings: SettingsStore(defaults: defaults))
        let format = try #require(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false))
        let first = try #require(AudioTapProcessor(inputFormat: format))
        let second = try #require(AudioTapProcessor(inputFormat: format))
        return Recordings(service: service, first: first, second: second)
    }

    @Test func aDelayedReadingFromACancelledRecordingCannotWarnTheNextOne() throws {
        let recordings = try makeRecordings()
        let service = recordings.service, first = recordings.first, second = recordings.second
        service.beginMetering(first)
        service.endMetering()
        service.beginMetering(second)

        service.publishMeter(rms: 0.3, inputIsSilent: true, from: first)

        #expect(!service.inputIsSilent)
        #expect(service.level == 0)
    }

    @Test func aDelayedReadingFromACancelledRecordingCannotClearTheNextOnesWarning() throws {
        let recordings = try makeRecordings()
        let service = recordings.service, first = recordings.first, second = recordings.second
        service.beginMetering(first)
        service.endMetering()
        service.beginMetering(second)
        service.publishMeter(rms: 0, inputIsSilent: true, from: second)
        #expect(service.inputIsSilent)

        service.publishMeter(rms: 0.3, inputIsSilent: false, from: first)

        #expect(service.inputIsSilent)
    }

    @Test func aReadingAfterTheRecordingEndedIsDropped() throws {
        let recordings = try makeRecordings()
        let service = recordings.service, first = recordings.first
        service.beginMetering(first)
        service.endMetering()

        service.publishMeter(rms: 0.3, inputIsSilent: true, from: first)

        #expect(!service.inputIsSilent)
        #expect(service.level == 0)
    }

    @Test func theLiveRecordingsReadingsArePublished() throws {
        let recordings = try makeRecordings()
        let service = recordings.service, first = recordings.first
        service.beginMetering(first)

        service.publishMeter(rms: 0.1, inputIsSilent: true, from: first)

        #expect(service.inputIsSilent)
        #expect(service.level > 0)
    }
}
