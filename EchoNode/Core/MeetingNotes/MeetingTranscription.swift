import FluidAudio
import Foundation

nonisolated struct MeetingTranscriptionResult: Sendable {
    let words: [MeetingWord]
    let duration: TimeInterval
}

nonisolated enum MeetingTranscriptionError: Error, Equatable {
    case noWords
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
        let text = UnknownTokenFilter.strip(transcript.text)
        let words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { throw MeetingTranscriptionError.noWords }
        let timed = timedWords(from: transcript.tokenTimings ?? [], engine: engine)
        let matches = MeetingWordAlignment.align(
            transcript: words.map(normalized), timed: timed.map { normalized($0.text) }
        )
        return words.enumerated().map { index, word in
            guard let timedIndex = matches[index] else { return MeetingWord(text: word, start: nil, end: nil) }
            return MeetingWord(text: word, start: timed[timedIndex].start, end: timed[timedIndex].end)
        }
    }

    /// SentencePiece continuations belong to the previous timed word. Whisper
    /// and Apple Speech return word or phrase runs instead of subword pieces.
    private static func timedWords(from timings: [TokenTiming], engine: TranscriptionEngineKind) -> [MeetingWord] {
        let usesSubwords = engine == .parakeet || engine == .parakeetUltra || engine == .nemotronStreaming
        var result: [MeetingWord] = []
        var current: MeetingWord?
        var boundaryPending = false
        for timing in timings {
            let startsWord = timing.token.hasPrefix("▁") || timing.token.first?.isWhitespace == true
            let raw = timing.token.replacingOccurrences(of: "▁", with: " ")
            let filtered = engine == .nemotronStreaming
                ? NemotronArtifactFilter.stripLeakedTokens(raw) : UnknownTokenFilter.strip(raw)
            let pieces = filtered.split(whereSeparator: \.isWhitespace)
            if pieces.isEmpty {
                boundaryPending = boundaryPending || startsWord
                continue
            }
            let valid = timing.startTime.isFinite && timing.endTime.isFinite && timing.startTime >= 0
                && timing.endTime >= timing.startTime
            for (index, piece) in pieces.enumerated() {
                if !usesSubwords || startsWord || boundaryPending || index > 0 {
                    if let current {
                        result.append(current)
                    }
                    current = nil
                }
                if let previous = current {
                    let end = valid && previous.end != nil && timing.endTime >= (previous.start ?? .infinity)
                        ? timing.endTime : nil
                    current = MeetingWord(text: previous.text + String(piece), start: end == nil ? nil : previous.start, end: end)
                } else {
                    current = MeetingWord(text: String(piece), start: valid ? timing.startTime : nil, end: valid ? timing.endTime : nil)
                }
                boundaryPending = false
            }
        }
        if let current {
            result.append(current)
        }
        return result
    }

    private static func normalized(_ text: String) -> String {
        String(text.precomposedStringWithCanonicalMapping.lowercased().filter { $0.isLetter || $0.isNumber })
    }
}
