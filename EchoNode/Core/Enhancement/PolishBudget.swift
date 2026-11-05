import Foundation

/// Budget instructions, field context and output together. The reserve covers
/// framework framing beyond the plain prompt count on macOS 26.4 and later.
nonisolated enum PolishBudget {
    static func responseAllowance(text: String, tone: ToneStyle) -> Int {
        PolishPromptBuilder.maximumResponseTokens(text: text, tone: tone) ?? max(96, text.utf8.count / 2 + 24)
    }

    static func fits(inputTokens: Int, responseTokens: Int, contextSize: Int) -> Bool {
        let available = contextSize - min(contextSize, 256)
        return inputTokens >= 0 && responseTokens >= 0 && responseTokens <= available
            && inputTokens <= available - responseTokens
    }
}
