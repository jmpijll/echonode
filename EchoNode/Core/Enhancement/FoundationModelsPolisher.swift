import Foundation
import FoundationModels

/// AI-grade polish layered on top of the M5 rule pipeline's output, using
/// Apple's on-device Foundation Models framework (macOS 26+).
///
/// Per ADR 0003: the rule pipeline's output is never at risk — availability
/// is checked live on every call (never assumed), and any failure (model
/// unavailable, guardrail refusal, rate limit, anything) falls back to the
/// input text unchanged. A fresh `LanguageModelSession` is created per call
/// since each dictation is an independent rewrite, not a conversation.
actor FoundationModelsPolisher {
    /// `nonisolated` — see `CommandModelSession.isAvailable`.
    nonisolated var isAvailable: Bool {
        SystemLanguageModel.default.availability == .available
    }

    /// `languageHint` — see `PolishPromptBuilder.languageHint(selected:detectedCode:)`
    /// — is resolved by the caller rather than taking the raw language +
    /// detected-code pair here, to keep this parameter list short.
    func polish(
        _ text: String,
        context: String?,
        intensity: CleanupIntensity,
        tone: ToneStyle,
        languageHint: PolishPromptBuilder.LanguageHint?
    ) async -> String {
        guard PolishPromptBuilder.shouldAttempt(isAvailable: isAvailable, intensity: intensity, text: text) else {
            return text
        }
        do {
            let session = LanguageModelSession(
                instructions: PolishPromptBuilder.instructions(intensity: intensity, tone: tone, languageHint: languageHint)
            )
            let prompt = PolishPromptBuilder.prompt(text: text, context: context)
            let response = try await session.respond(to: prompt)
            let polished = PolishPromptBuilder.stripMarkdownArtifacts(
                response.content.trimmingCharacters(in: .whitespacesAndNewlines)
            )
            return polished.isEmpty ? text : polished
        } catch {
            Log.ai.warning("Foundation Models polish failed, using rule-pipeline output: \(error.localizedDescription, privacy: .public)")
            return text
        }
    }
}
