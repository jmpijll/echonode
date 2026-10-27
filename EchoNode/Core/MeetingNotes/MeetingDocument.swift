import Foundation

nonisolated enum MeetingDocument {
    static func render(lines: [MeetingTranscriptLine], notes: [String], names: [String: String]) -> String {
        let transcript = lines.map { line in
            let seconds = max(0, Int(line.start))
            let time = String(format: "%d:%02d", seconds / 60, seconds % 60)
            let speaker = line.speaker.map { names[$0, default: $0] } ?? "?"
            return "[\(time)] \(speaker): \(line.words.joined(separator: " "))"
        }.joined(separator: "\n")
        let parts = notes.enumerated().map { "## \($0.offset + 1)\n\n\($0.element)" }.joined(separator: "\n\n")
        return parts.isEmpty ? transcript : "\(parts)\n\n---\n\n\(transcript)"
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
