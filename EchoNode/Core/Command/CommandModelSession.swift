import Foundation
import FoundationModels

/// Abstraction over `CommandModelSession` so `CommandModeCoordinator` and
/// `TransformRunner` can be tested without Apple Intelligence.
nonisolated protocol CommandModelRunning: Sendable {
    var isAvailable: Bool { get }
    func run(instruction: String, selectedText: String?) async -> String?
}

/// Runs a single Command Mode instruction through Apple's on-device
/// Foundation Models framework.
///
/// Unlike `FoundationModelsPolisher`, there is no rule-based fallback for
/// open-ended instruction-following — unavailability or failure
/// returns `nil` so the caller can surface "Command Mode needs Apple
/// Intelligence" rather than silently doing something else. A fresh
/// `LanguageModelSession` is created per command, optionally at recording start;
/// each prepared session is consumed once and commands remain independent.
actor CommandModelSession: DictationModelPrewarming, CommandModelRunning {
    private var recordingWarmup: (id: UUID, session: LanguageModelSession)?
    private var lastResponseAt: ContinuousClock.Instant?
    #if DEBUG
        private(set) var latencyResponseCount = 0
    #endif

    func prewarm(recordingID: UUID) {
        guard !Task.isCancelled, isAvailable,
              Self.shouldPrewarm(lastResponseAt: lastResponseAt, now: ContinuousClock.now) else { return }
        let session = LanguageModelSession(instructions: CommandPromptBuilder.instructions())
        session.prewarm()
        recordingWarmup = (recordingID, session)
    }

    /// Repeated preparation slowed already-warm commands in the matched replay.
    /// Only a completed demand response establishes recency; a hint does not.
    nonisolated static func shouldPrewarm(lastResponseAt: ContinuousClock.Instant?, now: ContinuousClock.Instant) -> Bool {
        guard let lastResponseAt else { return true }
        return lastResponseAt.duration(to: now) >= .seconds(10)
    }

    func discardPrewarm(recordingID: UUID) {
        guard recordingWarmup?.id == recordingID else { return }
        recordingWarmup = nil
    }

    /// `nonisolated` because the underlying `SystemLanguageModel.default.availability`
    /// read is already synchronous and thread-safe (a `Sendable` singleton) —
    /// this lets callers check availability synchronously, e.g. before
    /// starting a recording, without needing to `await` the actor.
    nonisolated var isAvailable: Bool {
        SystemLanguageModel.default.availability == .available
    }

    func run(instruction: String, selectedText: String?) async -> String? {
        let prepared = recordingWarmup?.session
        recordingWarmup = nil
        guard isAvailable, !instruction.isEmpty else { return nil }
        do {
            let session = prepared ?? LanguageModelSession(instructions: CommandPromptBuilder.instructions())
            let prompt = CommandPromptBuilder.prompt(instruction: instruction, selectedText: selectedText)
            let response = try await session.respond(to: prompt)
            lastResponseAt = ContinuousClock.now
            #if DEBUG
                latencyResponseCount += 1
            #endif
            let result = response.content.trimmingCharacters(in: .whitespacesAndNewlines)
            return result.isEmpty ? nil : result
        } catch {
            Log.ai.warning("Command Mode failed: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }
}
