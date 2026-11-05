import Foundation
import NaturalLanguage

/// Independent model calls bound long prose, preserving the exact whitespace
/// between groups. A failed group never discards successful edits elsewhere.
nonisolated enum PolishChunks {
    struct Chunk: Equatable {
        let text: String
        let leading: String
        let trailing: String

        init(_ original: String) {
            text = original.trimmingCharacters(in: .whitespacesAndNewlines)
            leading = String(original.prefix(while: \.isWhitespace))
            trailing = text.isEmpty ? "" : String(original.reversed().prefix(while: \.isWhitespace).reversed())
        }

        func replacing(with output: String) -> String {
            leading + output.trimmingCharacters(in: .whitespacesAndNewlines) + trailing
        }
    }

    /// Short dictations keep their existing single call. A sentence is atomic:
    /// splitting a run-on at an arbitrary word could change correction scope
    /// or capitalize a word in the middle of a sentence.
    static func split(_ text: String, targetWords: Int = 80) -> [Chunk] {
        guard text.split(whereSeparator: \.isWhitespace).count > max(1, targetWords) else { return [Chunk(text)] }
        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = text
        // NLTokenizer also emits blank-line tokens. Treat only actual
        // sentences as units so a paragraph gap cannot detach a correction.
        let sentences = tokenizer.tokens(for: text.startIndex ..< text.endIndex).filter {
            text[$0].contains { !$0.isWhitespace }
        }
        var chunks: [Chunk] = []
        var start = text.startIndex
        var count = 0
        for (index, range) in sentences.enumerated() {
            let sentence = String(text[range])
            let words = sentence.split(whereSeparator: \.isWhitespace).count
            let gapStart = index == 0 ? text.startIndex : sentences[index - 1].upperBound
            let paragraph = text[gapStart ..< range.lowerBound].contains(where: \.isNewline)
                || (index > 0 && text[sentences[index - 1]].contains(where: \.isNewline))
            if count > 0, count + words > max(1, targetWords) || paragraph, !SelfCorrectionResolver.startsCorrection(sentence) {
                chunks.append(Chunk(String(text[start ..< range.lowerBound])))
                start = range.lowerBound
                count = 0
            }
            count += words
        }
        chunks.append(Chunk(String(text[start...])))
        return chunks
    }

    static func polish(
        _ text: String, tone: ToneStyle,
        generate: (String, Bool) async -> String
    ) async -> String {
        guard !Task.isCancelled else { return text }
        let chunks: [Chunk]
        // Measured eager grouping slowed ordinary dictations. Try those once;
        // only a rejected result pays for recovery groups. This includes the
        // owner's 100–130-word range without changing its successful path.
        if text.split(whereSeparator: \.isWhitespace).count <= 600 {
            let candidate = await generate(text, true)
            let decision = checked(input: text, output: candidate, tone: tone)
            if decision.rejection == nil {
                return decision.text
            }
            chunks = split(text, targetWords: 60)
            if chunks.count == 1 {
                return decision.text
            }
        } else {
            chunks = split(text)
        }
        var result = ""
        for (index, chunk) in chunks.enumerated() {
            guard !Task.isCancelled else {
                result += chunks[index...].map { $0.replacing(with: $0.text) }.joined()
                break
            }
            let candidate = await generate(chunk.text, index == 0)
            let output = checked(input: chunk.text, output: candidate, tone: tone)
            result += chunk.replacing(with: output.text)
        }
        return result
    }

    private static func checked(input: String, output: String, tone: ToneStyle) -> PolishSafetyCheck.Decision {
        let decision = PolishSafetyCheck.check(input: input, output: output, tone: tone)
        if let rejection = decision.rejection {
            Log.ai.notice("Polish rejected (\(rejection.rawValue, privacy: .public)); keeping this group's pre-polish text")
        }
        return decision
    }
}
