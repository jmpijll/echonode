import Darwin
import Foundation

nonisolated enum MeetingDocument {
    static func render(lines: [MeetingTranscriptLine], notes: [String], names: [String: String]) -> String {
        let transcript = lines.map { line in
            let timestamp = line.start.map { start in
                let seconds = max(0, Int(start))
                return "[\(String(format: "%d:%02d", seconds / 60, seconds % 60))] "
            } ?? ""
            let speaker = line.speaker.map { resolvedName($0, names: names) } ?? String(localized: "Unknown speaker")
            return "\(timestamp)\(speaker): \(line.words.joined(separator: " "))"
        }.joined(separator: "\n")
        let parts = notes.enumerated().map { index, note in
            "## \(index + 1)\n\n\(renamingSpeakers(in: note, names: names))"
        }.joined(separator: "\n\n")
        let total = lines.reduce(0) { $0 + $1.words.count }
        let unattributed = lines.filter { $0.speaker == nil }.reduce(0) { $0 + $1.words.count }
        let warning = total > 0 && unattributed * 10 >= total
            ? "> \(String(localized: "Some words could not be attributed to a speaker."))\n\n" : ""
        let transcriptSection = "# \(String(localized: "Transcript"))\n\n\(warning)\(transcript)"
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

    /// Stage the complete document beside the source, then publish it without overwriting.
    ///
    /// `@concurrent` because staging and linking touch the disk (which may be a
    /// slow or network volume): awaited from the main actor, the write must not
    /// run on it. `write` stays injectable so a failing volume can be tested.
    @concurrent
    static func writeNew(
        _ text: String, beside source: URL,
        write: @Sendable (Data, FileHandle) throws -> Void = { try $1.write(contentsOf: $0) }
    ) async throws -> URL {
        let base = source.deletingPathExtension()
        let temporary = base.deletingLastPathComponent().appendingPathComponent(".meeting-\(UUID().uuidString).tmp")
        let descriptor = open(temporary.path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer {
            try? handle.close()
            try? FileManager.default.removeItem(at: temporary)
        }
        try write(Data(text.utf8), handle)
        try handle.close()
        var destination = base.appendingPathExtension("md")
        var suffix = 1
        while true {
            do {
                try FileManager.default.linkItem(at: temporary, to: destination)
                return destination
            } catch {
                guard (error as NSError).domain == NSCocoaErrorDomain,
                      (error as NSError).code == NSFileWriteFileExistsError else { throw error }
                destination = URL(fileURLWithPath: "\(base.path) (\(suffix)).md")
                suffix += 1
            }
        }
    }

    /// Overwrite an already published Markdown file — see `writeNew` for why
    /// this runs on the concurrent pool.
    @concurrent
    static func write(_ text: String, to destination: URL) async throws {
        try Data(text.utf8).write(to: destination, options: .atomic)
    }
}
