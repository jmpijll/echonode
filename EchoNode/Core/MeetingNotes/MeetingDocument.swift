import Foundation

nonisolated enum MeetingDocument {
    static func render(lines: [MeetingTranscriptLine], notes: [String], names: [String: String]) -> String {
        let transcript = lines.map { line in
            let seconds = max(0, Int(line.start))
            let time = String(format: "%d:%02d", seconds / 60, seconds % 60)
            let speaker = line.speaker.map { resolvedName($0, names: names) } ?? "?"
            return "[\(time)] \(speaker): \(line.words.joined(separator: " "))"
        }.joined(separator: "\n")
        let parts = notes.enumerated().map { index, note in
            "## \(index + 1)\n\n\(renamingSpeakers(in: note, names: names))"
        }.joined(separator: "\n\n")
        let transcriptSection = "# \(String(localized: "Transcript"))\n\n\(transcript)"
        return parts.isEmpty ? transcriptSection : "# \(String(localized: "Notes"))\n\n\(parts)\n\n\(transcriptSection)"
    }

    private static func resolvedName(_ label: String, names: [String: String]) -> String {
        let name = names[label, default: label].trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? label : name
    }

    private static func renamingSpeakers(in text: String, names: [String: String]) -> String {
        let alternatives = names.keys.sorted { $0.count > $1.count }.map(NSRegularExpression.escapedPattern).joined(separator: "|")
        guard !alternatives.isEmpty,
              let regex = try? NSRegularExpression(pattern: "(?<![A-Za-z0-9_])(\(alternatives))(?![A-Za-z0-9_])") else { return text }
        let matches = regex.matches(in: text, range: NSRange(text.startIndex..., in: text))
        var result = text
        for match in matches.reversed() {
            guard let range = Range(match.range(at: 1), in: result) else { continue }
            let label = String(result[range])
            result.replaceSubrange(range, with: resolvedName(label, names: names))
        }
        return result
    }

    /// A new sibling is chosen so an existing file is never intentionally replaced.
    static func writeNew(_ text: String, beside source: URL) throws -> URL {
        let base = source.deletingPathExtension()
        var destination = base.appendingPathExtension("md")
        var suffix = 1
        let data = Data(text.utf8)
        while true {
            do {
                try data.write(to: destination, options: .withoutOverwriting)
                return destination
            } catch {
                guard (error as NSError).domain == NSCocoaErrorDomain,
                      (error as NSError).code == NSFileWriteFileExistsError else { throw error }
                destination = URL(fileURLWithPath: "\(base.path) (\(suffix)).md")
                suffix += 1
            }
        }
    }
}
