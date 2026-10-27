import Foundation
import FoundationModels

nonisolated enum MeetingNotesError: Error, Equatable {
    case unavailable
    case inputTooLarge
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

    /// The counter sees the whole prompt, including instructions. A nil count
    /// uses UTF-8 bytes as a conservative estimate for the input tokens.
    static func plan(
        _ text: String, context: Int, instructions: String, prefix: String,
        tokenCount: (String) async throws -> Int?
    ) async throws -> [String] {
        let inputBudget = context - 1024 - 256 // response and framework framing
        guard inputBudget > 0 else { throw MeetingNotesError.inputTooLarge }
        var chunks = split(text, maximumCharacters: max(1, inputBudget / 3))
        var index = 0
        while index < chunks.count {
            try Task.checkCancellation()
            let prompt = instructions + "\n" + prefix + chunks[index]
            let measured = try await tokenCount(prompt)
            try Task.checkCancellation()
            let count = measured ?? prompt.utf8.count
            let unsplittable = chunks[index].count == 1
            if count > inputBudget || (unsplittable && prompt.utf8.count > inputBudget) {
                guard !unsplittable else { throw MeetingNotesError.inputTooLarge }
                let parts = split(chunks[index], maximumCharacters: max(1, chunks[index].count / 2))
                chunks.replaceSubrange(index ... index, with: parts)
            } else {
                index += 1
            }
        }
        return chunks
    }
}

actor MeetingNotesGenerator {
    func generate(transcript: String, progress: @escaping @Sendable (Int, Int) -> Void) async throws -> [String] {
        let model = SystemLanguageModel.default
        guard case .available = model.availability else { throw MeetingNotesError.unavailable }
        let majorVersion = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
        let context = majorVersion >= 27 ? 8192 : 4096
        let instructions = """
        Write draft meeting notes using only the transcript. Preserve its language. Do not invent names, decisions, \
        or owners. If an action's owner is not stated, say owner unknown.
        """
        let prefix = "Summarize this part, including decisions and action items:\n\n"
        let chunks = try await MeetingNotesChunks.plan(
            transcript, context: context, instructions: instructions, prefix: prefix
        ) { prompt in
            if #available(macOS 26.4, *) {
                return try? await model.tokenCount(for: prompt)
            }
            return nil
        }
        var sections: [String] = []
        for (index, chunk) in chunks.enumerated() {
            try Task.checkCancellation()
            let session = LanguageModelSession(model: model, instructions: instructions)
            let response = try await session.respond(to: prefix + chunk, options: GenerationOptions(maximumResponseTokens: 1024))
            try Task.checkCancellation()
            sections.append(response.content)
            progress(index + 1, chunks.count)
        }
        // Keeping each part is the reduction: no final model call can silently drop a section.
        return sections
    }
}
