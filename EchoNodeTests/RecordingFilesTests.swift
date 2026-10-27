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
        let decoded = try await AudioFileDecoder.decode(fileURL: #require(files.url(for: name)))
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
        let foreign = files.directory.appending(path: "notes.txt")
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

    @Test func aNameWithPathComponentsIsNeverDeleted() throws {
        let files = try makeFiles(at: Clock(Date()))
        _ = try files.write(tone(seconds: 0.5))
        let outside = files.directory.deletingLastPathComponent().appending(path: "outside.txt")
        try "outside".write(to: outside, atomically: true, encoding: .utf8)

        files.remove("../outside.txt")
        files.remove("../outside.txt.m4a")
        files.remove("/" + outside.path)

        #expect(FileManager.default.fileExists(atPath: outside.path))
        #expect(files.url(for: "../outside.txt") == nil)
        #expect(files.url(for: "sub/1800000000-0F0F0F0F-0F0F-0F0F-0F0F-0F0F0F0F0F0F.m4a") == nil)
        #expect(!files.contains("../outside.txt"))
    }

    @Test func aSymlinkNamedLikeARecordingIsRemovedWithoutTouchingItsTarget() throws {
        let files = try makeFiles(at: Clock(Date(timeIntervalSince1970: 1_800_000_000)))
        try FileManager.default.createDirectory(at: files.directory, withIntermediateDirectories: true)
        let outside = files.directory.deletingLastPathComponent().appending(path: "target.txt")
        try "target".write(to: outside, atomically: true, encoding: .utf8)
        let name = "1800000000-0F0F0F0F-0F0F-0F0F-0F0F-0F0F0F0F0F0F.m4a"
        try FileManager.default.createSymbolicLink(at: files.directory.appending(path: name), withDestinationURL: outside)

        files.removeAll()

        #expect(FileManager.default.fileExists(atPath: outside.path))
        #expect(!files.contains(name))
    }

    @Test func aSymlinkedFolderCannotRedirectADeleteToAnotherFolder() throws {
        let clock = Clock(Date(timeIntervalSince1970: 1_800_000_000))
        let base = try GeneratedAudioFile.makeDirectory()
        let real = base.appending(path: "Real", directoryHint: .isDirectory)
        let other = base.appending(path: "Other", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        let name = "1800000000-0F0F0F0F-0F0F-0F0F-0F0F-0F0F0F0F0F0F.m4a"
        let bystander = other.appending(path: name)
        try "x".write(to: bystander, atomically: true, encoding: .utf8)
        let files = RecordingFiles(directory: real) { clock.date }

        files.remove(name)

        #expect(FileManager.default.fileExists(atPath: bystander.path))
    }

    @Test func filesThatOnlyLookLikeRecordingsAreLeftAlone() throws {
        let clock = Clock(Date(timeIntervalSince1970: 1_800_000_000))
        let files = try makeFiles(at: clock)
        try FileManager.default.createDirectory(at: files.directory, withIntermediateDirectories: true)
        let lookalikes = ["2026-tax-return.txt", "1700000000-notes.m4a", "1700000000-0F0F0F0F-0F0F-0F0F-0F0F-0F0F0F0F0F0F.txt", "1-2-3"]
        for name in lookalikes {
            try "mine".write(to: files.directory.appending(path: name), atomically: true, encoding: .utf8)
        }
        clock.date.addTimeInterval(60 * day)

        files.purgeExpired()
        files.removeAll()

        for name in lookalikes {
            #expect(FileManager.default.fileExists(atPath: files.directory.appending(path: name).path), "\(name)")
        }
        #expect(files.totalBytes() == 0)
    }

    @Test func aRecordingWrittenWithAClockThatWasAheadIsPurgedOnceItIsTooFarInTheFuture() throws {
        let clock = Clock(Date(timeIntervalSince1970: 1_800_000_000))
        let files = try makeFiles(at: clock)
        clock.date.addTimeInterval(30 * day)
        let skewed = try files.write(tone(seconds: 0.5))
        clock.date = Date(timeIntervalSince1970: 1_800_000_000)
        let current = try files.write(tone(seconds: 0.5))

        files.purgeExpired()

        #expect(!files.contains(skewed))
        #expect(files.contains(current))
    }

    @Test func aSmallClockSkewDoesNotExpireAFreshRecording() throws {
        let clock = Clock(Date(timeIntervalSince1970: 1_800_000_000))
        let files = try makeFiles(at: clock)
        clock.date.addTimeInterval(10 * 60)
        let name = try files.write(tone(seconds: 0.5))
        clock.date = Date(timeIntervalSince1970: 1_800_000_000)

        #expect(files.purgeExpired() == 0)
        #expect(files.contains(name))
    }

    @Test func aMissingDirectoryIsNotAnError() {
        let files = RecordingFiles(directory: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
        #expect(files.purgeExpired() == 0)
        #expect(files.totalBytes() == 0)
        files.removeAll()
    }

    @Test func theCreationDateComesFromTheFileName() {
        let date = RecordingFiles.creationDate(fromName: "1800000000-0F0F0F0F-0F0F-0F0F-0F0F-0F0F0F0F0F0F.m4a")
        #expect(date == Date(timeIntervalSince1970: 1_800_000_000))
        #expect(RecordingFiles.creationDate(fromName: "notes.txt") == nil)
    }
}
