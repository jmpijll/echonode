@testable import EchoNode
import Foundation
import Testing

struct MeetingDocumentTests {
    @Test func rendersRenamedSpeakersAndAllNotes() {
        let lines = [MeetingTranscriptLine(speaker: "S1", start: 61, words: ["hello"])]
        let document = MeetingDocument.render(lines: lines, notes: ["first S1 and S10", "second"], names: ["S1": "Alex"])
        #expect(document.contains("[1:01] Alex: hello"))
        #expect(document.contains("first Alex and S10"))
        #expect(document.contains("second"))
    }

    @Test func renamingDoesNotCascadeIntoAnotherLabel() {
        let document = MeetingDocument.render(lines: [], notes: ["S1 S2"], names: ["S1": "S2", "S2": "Alex"])
        #expect(document.contains("S2 Alex"))
    }

    @Test func unattributedWarningAppearsAtTenPercent() {
        let warning = String(localized: "Some words could not be attributed to a speaker.")
        let unknown = MeetingTranscriptLine(speaker: nil, start: nil, words: ["unmatched"])
        let nineKnown = MeetingTranscriptLine(speaker: "S1", start: 0, words: Array(repeating: "word", count: 9))
        let tenKnown = MeetingTranscriptLine(speaker: "S1", start: 0, words: Array(repeating: "word", count: 10))
        #expect(MeetingDocument.render(lines: [unknown, nineKnown], notes: [], names: [:]).contains(warning))
        #expect(!MeetingDocument.render(lines: [unknown, tenKnown], notes: [], names: [:]).contains(warning))
    }

    @Test func failedWriteLeavesNoPartialExportOrTemporaryFile() async throws {
        enum Failure: Error, Equatable { case write }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appendingPathComponent("meeting.wav")
        await #expect(throws: Failure.write) {
            try await MeetingDocument.writeNew("long output", beside: source) { _, handle in
                try handle.write(contentsOf: Data("partial".utf8))
                throw Failure.write
            }
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty)
    }

    @Test func choosesANewSiblingInsteadOfOverwriting() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appendingPathComponent("meeting.wav")
        let existing = directory.appendingPathComponent("meeting.md")
        try "old".write(to: existing, atomically: true, encoding: .utf8)
        let saved = try await MeetingDocument.writeNew("new", beside: source)
        #expect(saved.lastPathComponent == "meeting (1).md")
        #expect(try String(contentsOf: existing, encoding: .utf8) == "old")
        #expect(try String(contentsOf: saved, encoding: .utf8) == "new")
    }

    @Test func overwritingAnExistingSiblingReplacesItsContents() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let destination = directory.appendingPathComponent("meeting.md")
        try await MeetingDocument.write("first", to: destination)
        try await MeetingDocument.write("second", to: destination)
        #expect(try String(contentsOf: destination, encoding: .utf8) == "second")
    }
}
