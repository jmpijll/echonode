@testable import EchoNode
import Foundation
import Testing

struct MeetingDiarizerStorageTests {
    private enum LoadFailure: Error { case failed }

    @Test func failedMeetingLoadCannotPurgeVoiceLockFiles() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let voice = root.appendingPathComponent("FluidAudio/Models/speaker-diarization-coreml")
        try FileManager.default.createDirectory(at: voice, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let fixture = voice.appendingPathComponent("voice-model")
        try Data("voice".utf8).write(to: fixture)
        do {
            let _: Bool = try await MeetingDiarizerStorage.load(in: root.appendingPathComponent("EchoNode")) { directory in
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try FileManager.default.removeItem(at: directory)
                throw LoadFailure.failed
            }
            Issue.record("Expected the fake loader to fail")
        } catch is LoadFailure {}
        #expect(try Data(contentsOf: fixture) == Data("voice".utf8))
    }
}
