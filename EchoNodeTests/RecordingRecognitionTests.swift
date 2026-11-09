@testable import EchoNode
import Foundation
import Testing

struct RecordingRecognitionTests {
    @Test func reuseRequiresExactlyTheFinalWholeClipPCMAndConfiguration() {
        let result = Transcript(text: "The complete transcript.", detectedLanguageCode: "en")
        let snapshot = RecordingRecognition(samples: [1, 2, 3], language: .auto, engine: .parakeetUltra, transcript: result)
        #expect(snapshot.matching([1, 2, 3], language: .auto, engine: .parakeetUltra)?.text == result.text)
        #expect(snapshot.matching([1, 2], language: .auto, engine: .parakeetUltra) == nil)
        #expect(snapshot.matching([1, 2, 4], language: .auto, engine: .parakeetUltra) == nil)
        #expect(snapshot.matching([1, 3, 2], language: .auto, engine: .parakeetUltra) == nil)
        #expect(snapshot.matching([1, 2, 3], language: .init(isoCode: "nl"), engine: .parakeetUltra) == nil)
        #expect(snapshot.matching([1, 2, 3], language: .auto, engine: .whisper) == nil)
    }

    @Test func lateSamplesCannotMutateTheAudioTheCompletedPreviewRecognized() {
        var audio: [Float] = [1, 2, 3]
        let snapshot = RecordingRecognition(samples: audio, language: .auto, engine: .parakeetUltra, transcript: Transcript(text: "old"))
        audio.append(4)
        #expect(snapshot.matching(audio, language: .auto, engine: .parakeetUltra) == nil)
        #expect(snapshot.matching([1, 2, 3], language: .auto, engine: .parakeetUltra)?.text == "old")
    }
}
