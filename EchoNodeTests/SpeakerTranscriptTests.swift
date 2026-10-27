@testable import EchoNode
import Foundation
import Testing

struct SpeakerTranscriptTests {
    @Test func assignsWordsAndGroupsConsecutiveSpeakers() {
        let words = [
            MeetingWord(text: "Hello", start: 0, end: 0.5),
            MeetingWord(text: "there", start: 0.5, end: 1),
            MeetingWord(text: "Hi", start: 2, end: 2.5)
        ]
        let turns = [
            MeetingSpeakerTurn(speaker: "S2", start: 2, end: 3),
            MeetingSpeakerTurn(speaker: "S1", start: 0, end: 1)
        ]
        #expect(SpeakerTranscript.merge(words: words, turns: turns) == [
            MeetingTranscriptLine(speaker: "S1", start: 0, words: ["Hello", "there"]),
            MeetingTranscriptLine(speaker: "S2", start: 2, words: ["Hi"])
        ])
    }

    @Test func gapUsesNearestTurnBoundary() {
        let words = [MeetingWord(text: "word", start: 9, end: 9)]
        let turns = [
            MeetingSpeakerTurn(speaker: "long", start: 0, end: 8),
            MeetingSpeakerTurn(speaker: "short", start: 11, end: 12)
        ]
        #expect(SpeakerTranscript.merge(words: words, turns: turns).first?.speaker == "long")
    }

    @Test func missingTurnsKeepWordsWithUnknownSpeaker() {
        let words = [MeetingWord(text: "word", start: 1, end: 2)]
        #expect(SpeakerTranscript.merge(words: words, turns: []) == [
            MeetingTranscriptLine(speaker: nil, start: 1, words: ["word"])
        ])
    }
}
