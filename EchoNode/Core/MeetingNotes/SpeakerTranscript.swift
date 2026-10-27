import Foundation

nonisolated struct MeetingWord: Equatable, Sendable {
    let text: String
    let start: TimeInterval?
    let end: TimeInterval?
}

nonisolated struct MeetingSpeakerTurn: Equatable, Sendable {
    let speaker: String
    let start: TimeInterval
    let end: TimeInterval
}

nonisolated struct MeetingTranscriptLine: Equatable, Sendable {
    let speaker: String?
    let start: TimeInterval?
    var words: [String]
}

nonisolated enum SpeakerTranscript {
    /// Assign words by midpoint, choosing the nearest turn for gaps. Overlapping
    /// turns are resolved in chronological order so results are deterministic.
    static func merge(words: [MeetingWord], turns: [MeetingSpeakerTurn]) -> [MeetingTranscriptLine] {
        let orderedTurns = turns.sorted { $0.start < $1.start }
        var lines: [MeetingTranscriptLine] = []
        for word in words {
            let speaker: String?
            if let start = word.start, let end = word.end {
                let midpoint = (start + end) / 2
                speaker = orderedTurns.first { $0.start <= midpoint && midpoint <= $0.end }?.speaker
                    ?? orderedTurns.min { distance(midpoint, to: $0) < distance(midpoint, to: $1) }?.speaker
            } else {
                speaker = nil
            }
            if let last = lines.indices.last, lines[last].speaker == speaker {
                lines[last].words.append(word.text)
            } else {
                lines.append(MeetingTranscriptLine(speaker: speaker, start: word.start, words: [word.text]))
            }
        }
        return lines
    }

    static func anonymousLabels(_ turns: [MeetingSpeakerTurn]) -> [MeetingSpeakerTurn] {
        var labels: [String: String] = [:]
        return turns.sorted { $0.start < $1.start }.map { turn in
            let label = labels[turn.speaker] ?? "S\(labels.count + 1)"
            labels[turn.speaker] = label
            return MeetingSpeakerTurn(speaker: label, start: turn.start, end: turn.end)
        }
    }

    private static func distance(_ time: TimeInterval, to turn: MeetingSpeakerTurn) -> TimeInterval {
        max(turn.start - time, time - turn.end, 0)
    }
}
