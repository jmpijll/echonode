import Foundation
import FoundationModels

/// Runs a single Command Mode (M7) instruction through Apple's on-device
/// Foundation Models framework.
///
/// Unlike `FoundationModelsPolisher`, there is no rule-based fallback for
/// open-ended instruction-following (ADR 0006) — unavailability or failure
/// returns `nil` so the caller can surface "Command Mode needs Apple
/// Intelligence" rather than silently doing something else. A fresh
/// `LanguageModelSession` is created per call; each command is independent.
actor CommandModelSession {
    /// `nonisolated` because the underlying `SystemLanguageModel.default.availability`
    /// read is already synchronous and thread-safe (a `Sendable` singleton) —
    /// this lets callers check availability synchronously, e.g. before
    /// starting a recording, without needing to `await` the actor.
    nonisolated var isAvailable: Bool {
        SystemLanguageModel.default.availability == .available
    }

    func run(instruction: String, selectedText: String?) async -> String? {
        guard isAvailable, !instruction.isEmpty else { return nil }
        do {
            let session = LanguageModelSession(instructions: CommandPromptBuilder.instructions())
            let prompt = CommandPromptBuilder.prompt(instruction: instruction, selectedText: selectedText)
            let response = try await session.respond(to: prompt)
            let result = response.content.trimmingCharacters(in: .whitespacesAndNewlines)
            return result.isEmpty ? nil : result
        } catch {
            Log.ai.warning("Command Mode failed: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }
}
