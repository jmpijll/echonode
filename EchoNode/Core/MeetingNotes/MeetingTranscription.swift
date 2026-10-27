import FluidAudio
import Foundation

nonisolated struct MeetingTranscriptionResult: Sendable {
    let words: [MeetingWord]
    let duration: TimeInterval
}

nonisolated enum MeetingTranscriptionError: Error, Equatable {
    case missingTimings
    case incompleteTimings
}

@MainActor final class MeetingTranscription {
    private let models: ModelManager

    init(models: ModelManager) {
        self.models = models
    }

    func transcribe(fileURL: URL, engine: TranscriptionEngineKind, language: DictationLanguage) async throws -> MeetingTranscriptionResult {
        let audio = try await AudioFileDecoder.decode(fileURL: fileURL)
        try Task.checkCancellation()
        let transcript = try await models.transcribe(
            audio.samples, language: language, using: engine, includeWordConfidence: true, forMeeting: true
        )
        try Task.checkCancellation()
        let words = try Self.timedWords(from: transcript, engine: engine)
        return MeetingTranscriptionResult(words: words, duration: audio.duration)
    }

    static func timedWords(from transcript: Transcript, engine: TranscriptionEngineKind) throws -> [MeetingWord] {
        guard let timings = transcript.tokenTimings, !timings.isEmpty else {
            throw MeetingTranscriptionError.missingTimings
        }
        let words: [MeetingWord] = switch engine {
        case .parakeet, .parakeetUltra, .nemotronStreaming:
            buildWordTimings(from: timings).map {
                MeetingWord(text: $0.word, start: $0.startTime, end: $0.endTime)
            }
        case .whisper, .appleSpeech:
            timings.map {
                MeetingWord(text: $0.token.trimmingCharacters(in: .whitespacesAndNewlines), start: $0.startTime, end: $0.endTime)
            }.filter { !$0.text.isEmpty }
        }
        guard !words.isEmpty else { throw MeetingTranscriptionError.missingTimings }
        guard normalized(transcript.text) == normalized(words.map(\.text).joined()) else {
            throw MeetingTranscriptionError.incompleteTimings
        }
        return words
    }

    private static func normalized(_ text: String) -> String {
        String(text.precomposedStringWithCanonicalMapping.lowercased().filter { $0.isLetter || $0.isNumber })
    }
}
