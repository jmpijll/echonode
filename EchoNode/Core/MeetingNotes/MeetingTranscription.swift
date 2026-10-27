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
        let tokens = (transcript.tokenTimings ?? []).flatMap { timing -> [TimedPiece] in
            guard timing.startTime.isFinite, timing.endTime.isFinite, timing.startTime >= 0,
                  timing.endTime >= timing.startTime else { return [] }
            let raw = timing.token.replacingOccurrences(of: "▁", with: " ")
            let filtered = engine == .nemotronStreaming
                ? NemotronArtifactFilter.stripLeakedTokens(raw) : UnknownTokenFilter.strip(raw)
            return filtered.split(whereSeparator: \.isWhitespace).compactMap { piece in
                let value = normalized(String(piece))
                return value.isEmpty ? nil : TimedPiece(value: value, start: timing.startTime, end: timing.endTime)
            }
        }
        var cursor = 0
        return words.map { word in
            let target = normalized(word)
            guard !target.isEmpty, let match = find(target, in: tokens, startingAt: cursor) else {
                return MeetingWord(text: word, start: nil, end: nil)
            }
            cursor = match.endIndex + 1
            return MeetingWord(text: word, start: tokens[match.startIndex].start, end: tokens[match.endIndex].end)
        }
    }

    private struct TimedPiece {
        let value: String
        let start: TimeInterval
        let end: TimeInterval
    }

    /// Look ahead a bounded number of pieces; an unmatched transcript word
    /// never consumes a later timing and is kept without a speaker.
    private static func find(_ target: String, in tokens: [TimedPiece], startingAt cursor: Int) -> (startIndex: Int, endIndex: Int)? {
        guard cursor < tokens.count else { return nil }
        for start in cursor ..< min(tokens.count, cursor + 12) {
            var combined = ""
            for end in start ..< min(tokens.count, start + 12) {
                combined += tokens[end].value
                if combined == target {
                    return (start, end)
                }
                if !target.hasPrefix(combined) {
                    break
                }
            }
        }
        return nil
    }

    private static func normalized(_ text: String) -> String {
        String(text.precomposedStringWithCanonicalMapping.lowercased().filter { $0.isLetter || $0.isNumber })
    }
}
