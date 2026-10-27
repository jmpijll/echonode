import Foundation
import FoundationModels

nonisolated enum MeetingNotesError: Error {
    case unavailable
}

nonisolated enum MeetingNotesChunks {
    static func split(_ text: String, maximumCharacters: Int) -> [String] {
        guard !text.isEmpty, maximumCharacters > 0 else { return [] }
        var chunks: [String] = []
        var start = text.startIndex
        while start < text.endIndex {
            let limit = text.index(start, offsetBy: maximumCharacters, limitedBy: text.endIndex) ?? text.endIndex
            var end = limit
            if limit < text.endIndex, let newline = text[start ..< limit].lastIndex(of: "\n"), newline > start {
                end = text.index(after: newline)
            }
            chunks.append(String(text[start ..< end]))
            start = end
        }
        return chunks
    }
}

actor MeetingNotesGenerator {
    func generate(transcript: String, progress: @escaping @Sendable (Int, Int) -> Void) async throws -> [String] {
        let model = SystemLanguageModel.default
        guard case .available = model.availability else { throw MeetingNotesError.unavailable }
        let majorVersion = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
        let budget = (majorVersion >= 27 ? 8192 : 4096) / 2
        var chunks = MeetingNotesChunks.split(transcript, maximumCharacters: budget * 3)
        var index = 0
        while index < chunks.count {
            try Task.checkCancellation()
            let count: Int
            if #available(macOS 26.4, *) {
                count = (try? await model.tokenCount(for: chunks[index])) ?? (chunks[index].count + 2) / 3
            } else {
                count = (chunks[index].count + 2) / 3
            }
            if count > budget, chunks[index].count > 1 {
                let parts = MeetingNotesChunks.split(chunks[index], maximumCharacters: max(1, chunks[index].count / 2))
                chunks.replaceSubrange(index ... index, with: parts)
            } else {
                index += 1
            }
        }
        var sections: [String] = []
        for (index, chunk) in chunks.enumerated() {
            try Task.checkCancellation()
            let session = LanguageModelSession(model: model, instructions: """
            Write draft meeting notes using only the transcript. Preserve its language. Do not invent names, decisions, \
            or owners. If an action's owner is not stated, say owner unknown.
            """)
            let response = try await session.respond(to: "Summarize this part, including decisions and action items:\n\n\(chunk)")
            try Task.checkCancellation()
            sections.append(response.content)
            progress(index + 1, chunks.count)
        }
        // Keeping each part is the reduction: no final model call can silently drop a section.
        return sections
    }
}
