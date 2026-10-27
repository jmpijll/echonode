@testable import EchoNode
import Foundation
import Testing

struct RecordingFilesTests {
    private final nonisolated class Clock: @unchecked Sendable {
        var date: Date
        init(_ date: Date) {
            self.date = date
        }
    }

    private let day: TimeInterval = 24 * 60 * 60

    private func makeFiles(at clock: Clock) throws -> RecordingFiles {
        let directory = try GeneratedAudioFile.makeDirectory().appending(path: "Recordings", directoryHint: .isDirectory)
        return RecordingFiles(directory: directory) { clock.date }
    }

    private func tone(seconds: Double) -> [Float] {
        (0 ..< Int(16000 * seconds)).map { 0.4 * Float(sin(2 * Double.pi * 300 * Double($0) / 16000)) }
    }

    @Test func aWrittenRecordingDecodesBackToTheSameLength() async throws {
        let files = try makeFiles(at: Clock(Date()))

        let name = try files.write(tone(seconds: 2))

        #expect(files.contains(name))
        let decoded = try await AudioFileDecoder.decode(fileURL: files.url(for: name))
        // AAC pads the start and end by a frame or two.
        #expect(abs(decoded.duration - 2) < 0.2)
        #expect(decoded.samples.map(abs).max() ?? 0 > 0.2)
    }

    @Test func aRecordingIsCompressedWellBelowRawFloats() throws {
        let files = try makeFiles(at: Clock(Date()))

        _ = try files.write(tone(seconds: 10))

        let raw = Int64(10 * 16000 * MemoryLayout<Float>.size)
        #expect(files.totalBytes() > 0)
        #expect(files.totalBytes() < raw / 8)
    }

    @Test func purgeRemovesOnlyRecordingsOlderThanSevenDays() throws {
        let clock = Clock(Date(timeIntervalSince1970: 1_800_000_000))
        let files = try makeFiles(at: clock)
        let old = try files.write(tone(seconds: 0.5))
        clock.date.addTimeInterval(3 * day)
        let middle = try files.write(tone(seconds: 0.5))
        clock.date.addTimeInterval(4 * day + 60)
        let fresh = try files.write(tone(seconds: 0.5))

        let removed = files.purgeExpired()

        #expect(removed == 1)
        #expect(!files.contains(old))
        #expect(files.contains(middle))
        #expect(files.contains(fresh))
    }

    @Test func aRecordingExactlySevenDaysOldIsKeptUntilItPassesTheLimit() throws {
        let clock = Clock(Date(timeIntervalSince1970: 1_800_000_000))
        let files = try makeFiles(at: clock)
        let name = try files.write(tone(seconds: 0.5))

        clock.date.addTimeInterval(7 * day)
        #expect(files.purgeExpired() == 0)
        clock.date.addTimeInterval(1)
        #expect(files.purgeExpired() == 1)
        #expect(!files.contains(name))
    }

    @Test func purgeAndRemoveAllLeaveFilesThatAreNotRecordingsAlone() throws {
        let clock = Clock(Date(timeIntervalSince1970: 1_800_000_000))
        let files = try makeFiles(at: clock)
        let name = try files.write(tone(seconds: 0.5))
        let foreign = files.url(for: "notes.txt")
        try "keep me".write(to: foreign, atomically: true, encoding: .utf8)
        clock.date.addTimeInterval(30 * day)

        files.purgeExpired()
        #expect(!files.contains(name))
        #expect(FileManager.default.fileExists(atPath: foreign.path))

        let another = try files.write(tone(seconds: 0.5))
        files.removeAll()
        #expect(!files.contains(another))
        #expect(FileManager.default.fileExists(atPath: foreign.path))
    }

    @Test func aMissingDirectoryIsNotAnError() {
        let files = RecordingFiles(directory: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
        #expect(files.purgeExpired() == 0)
        #expect(files.totalBytes() == 0)
        files.removeAll()
    }

    @Test func theCreationDateComesFromTheFileName() {
        let date = RecordingFiles.creationDate(fromName: "1800000000-ABC.m4a")
        #expect(date == Date(timeIntervalSince1970: 1_800_000_000))
        #expect(RecordingFiles.creationDate(fromName: "notes.txt") == nil)
    }
}
