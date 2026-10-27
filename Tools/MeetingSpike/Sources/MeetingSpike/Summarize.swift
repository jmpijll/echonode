import Foundation
import FoundationModels

func runFoundationModelsInfo() async throws {
    let model = SystemLanguageModel.default
    print("availability: \(model.availability)")
    print("contextSize: \(model.contextSize)")
    let languages = model.supportedLanguages.compactMap { $0.languageCode?.identifier }.sorted()
    print("supported languages: \(Set(languages).sorted().joined(separator: " "))")
    let sample = String(repeating: "We should schedule the follow-up review for next Thursday and check the budget. ", count: 40)
    let tokens = try await model.tokenCount(for: sample)
    print("sample of \(sample.split(separator: " ").count) words = \(tokens) tokens")
}

/// Map-reduce summary: split the transcript on line boundaries into chunks of about
/// `chunkTokens` tokens, summarize each in its own session, then summarize the
/// summaries. Prints token counts and timings; the summary text is for a human to read.
func runSummarize(transcript path: String, out: String, chunkTokens: Int?) async throws {
    let model = SystemLanguageModel.default
    guard case .available = model.availability else {
        print("Foundation Models not available: \(model.availability)")
        return
    }
    let text = try String(contentsOfFile: path, encoding: .utf8)
    let lines = text.split(separator: "\n").map(String.init)
    let total = try await model.tokenCount(for: text)
    let context = model.contextSize
    print("transcript: \(lines.count) lines, \(text.split(separator: " ").count) words, \(total) tokens; context window \(context)")

    // Leave room for instructions and the answer inside the window.
    let budget = chunkTokens ?? max(1000, context / 2)
    var chunks: [String] = []
    var current: [String] = []
    var currentTokens = 0
    for line in lines {
        let cost = max(1, line.count / 3) // cheap estimate; the real count is checked below
        if currentTokens + cost > budget, !current.isEmpty {
            chunks.append(current.joined(separator: "\n"))
            current = []
            currentTokens = 0
        }
        current.append(line)
        currentTokens += cost
    }
    if !current.isEmpty {
        chunks.append(current.joined(separator: "\n"))
    }
    print("budget \(budget) tokens -> \(chunks.count) chunks")

    let instructions = """
    You write meeting notes from a transcript with speaker labels. Use only what the transcript says. \
    Do not invent names, numbers or decisions. Keep it short.
    """
    var partials: [String] = []
    var failures = 0
    let (_, mapSeconds) = try await timed {
        for (index, chunk) in chunks.enumerated() {
            let realTokens = try await model.tokenCount(for: chunk)
            do {
                let session = LanguageModelSession(model: model, instructions: instructions)
                let (response, seconds) = try await timed {
                    try await session
                        .respond(
                            to: "Summarize this part of a meeting in 3 to 6 bullet points. Note decisions and action items.\n\n\(chunk)"
                        )
                }
                partials.append(response.content)
                print("chunk \(index + 1)/\(chunks.count): \(realTokens) tokens in, \(fmt(seconds)) s")
            } catch {
                failures += 1
                print("chunk \(index + 1)/\(chunks.count): \(realTokens) tokens in, FAILED: \(error)")
            }
        }
    }
    let joined = partials.enumerated().map { "Part \($0.offset + 1):\n\($0.element)" }.joined(separator: "\n\n")
    let joinedTokens = try await model.tokenCount(for: joined)
    print("partial summaries: \(joinedTokens) tokens; map phase \(fmt(mapSeconds)) s, \(failures) failed chunks")

    let session = LanguageModelSession(model: model, instructions: instructions)
    let (final, reduceSeconds) = try await timed {
        try await session
            .respond(
                to: "These are notes for consecutive parts of one meeting. Write the final meeting notes: a 2 to 3 sentence overview, then Decisions, then Action items (with the owner if the notes name one). Merge duplicates.\n\n\(joined)"
            )
    }
    print("reduce: \(fmt(reduceSeconds)) s")
    try ("# Final\n\n\(final.content)\n\n# Partials\n\n\(joined)\n").write(toFile: out, atomically: true, encoding: .utf8)
}
