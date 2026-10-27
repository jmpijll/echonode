import Foundation

/// Gives every word the speaker whose turn overlaps its midpoint most (nearest turn
/// when none does), then joins consecutive words of one speaker into lines.
func runMerge(words path: String, turns turnsPath: String, out: String) throws {
    let words = try readJSON([Word].self, path)
    let turns = try readJSON([SpeakerTurn].self, turnsPath).sorted { $0.start < $1.start }
    var lines: [(speaker: String, start: Double, text: [String])] = []
    for word in words {
        let middle = (word.start + word.end) / 2
        let speaker = turns.first { $0.start <= middle && middle <= $0.end }?.speaker
            ?? turns.min { abs(($0.start + $0.end) / 2 - middle) < abs(($1.start + $1.end) / 2 - middle) }?.speaker
            ?? "?"
        if let last = lines.last, last.speaker == speaker {
            lines[lines.count - 1].text.append(word.text)
        } else {
            lines.append((speaker, word.start, [word.text]))
        }
    }
    let rendered = lines.map { line in
        let minutes = Int(line.start) / 60
        let seconds = Int(line.start) % 60
        return "[\(minutes):\(String(format: "%02d", seconds))] \(line.speaker): \(line.text.joined(separator: " "))"
    }.joined(separator: "\n")
    try rendered.write(toFile: out, atomically: true, encoding: .utf8)
    print("wrote \(lines.count) speaker lines, \(words.count) words")
}
