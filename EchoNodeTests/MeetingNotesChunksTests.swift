@testable import EchoNode
import Testing

struct MeetingNotesChunksTests {
    @Test func chunksPreserveAllTextIncludingLongLines() {
        let input = "one\ntwo\n" + String(repeating: "x", count: 21)
        let chunks = MeetingNotesChunks.split(input, maximumCharacters: 5)
        #expect(chunks.joined() == input)
        #expect(chunks.allSatisfy { $0.count <= 5 })
    }

    @Test func emptyInputHasNoChunks() {
        #expect(MeetingNotesChunks.split("", maximumCharacters: 5).isEmpty)
    }
}

extension MeetingNotesChunksTests {
    @Test func byteFallbackRejectsOversizedGrapheme() async {
        let text = "a" + String(repeating: "\u{301}", count: 100_000)
        await #expect(throws: MeetingNotesError.inputTooLarge) {
            try await MeetingNotesChunks.plan(text, context: 4096, instructions: "instructions", prefix: "prompt") { _ in nil }
        }
    }

    @Test func tokenCounterIncludesPromptAndReservesResponseSpace() async throws {
        let text = String(repeating: "x", count: 6000)
        let chunks = try await MeetingNotesChunks.plan(text, context: 4096, instructions: "instructions", prefix: "prompt") {
            $0.utf8.count
        }
        #expect(chunks.joined() == text)
        #expect(chunks.count > 1)
        #expect(chunks.allSatisfy { "instructions\nprompt\($0)".utf8.count <= 4096 - 1024 - 256 })
    }

    @Test func rejectsUnsplittableGraphemeEvenWithAnOptimisticCounter() async {
        let text = "a" + String(repeating: "\u{301}", count: 3000)
        await #expect(throws: MeetingNotesError.inputTooLarge) {
            try await MeetingNotesChunks.plan(text, context: 4096, instructions: "", prefix: "") { _ in 1 }
        }
    }
}
