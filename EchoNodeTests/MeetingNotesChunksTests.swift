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
