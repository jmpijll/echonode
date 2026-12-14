import Foundation
import FoundationModels

/// One Command Mode model attempt, typed so callers can report what actually
/// happened. `run` used to collapse all of these into `nil`, which every caller
/// then showed as "Apple Intelligence is unavailable" — a false claim for a
/// selection that was merely too long, a cancelled request or an empty answer.
///
/// Every failure leaves the user's selection untouched: nothing is inserted,
/// nothing is recorded to History.
nonisolated enum CommandModelResult: Equatable, Sendable {
    /// The trimmed model output, ready to insert.
    case succeeded(String)
    /// Apple Intelligence is not available at all (off, unsupported, still
    /// downloading). Only this case means "unavailable".
    case unavailable
    /// The instruction plus selection did not fit the model's context window.
    case contextTooLong
    /// The request was cancelled before producing output.
    case cancelled
    /// The model answered, but with nothing usable after trimming.
    case emptyOutput
    /// Any other generation failure, with the framework's own description.
    case failed(String)
}

/// Abstraction over `CommandModelSession` so `CommandModeCoordinator` and
/// `TransformRunner` can be tested without Apple Intelligence.
nonisolated protocol CommandModelRunning: Sendable {
    var isAvailable: Bool { get }
    func run(instruction: String, selectedText: String?) async -> CommandModelResult
}

/// Runs a single Command Mode instruction through Apple's on-device
/// Foundation Models framework.
///
/// Unlike `FoundationModelsPolisher`, there is no rule-based fallback for
/// open-ended instruction-following — the caller gets a typed
/// `CommandModelResult` and surfaces an honest status message instead of
/// silently doing something else. A fresh `LanguageModelSession` is created per
/// command, optionally at recording start; each prepared session is consumed
/// once and commands remain independent.
actor CommandModelSession: DictationModelPrewarming, CommandModelRunning {
    /// The raw response call: the prompt goes in, the model's content comes
    /// out, or the framework's own error does. Injectable so tests can drive
    /// the real error mapping (context overflow, cancellation, empty output)
    /// without Apple Intelligence on the machine.
    typealias Generate = @Sendable (_ prompt: String, _ prepared: LanguageModelSession?) async throws -> String

    private let availability: @Sendable () -> Bool
    private let generate: Generate
    private var recordingWarmup: (id: UUID, session: LanguageModelSession)?
    private var lastResponseAt: ContinuousClock.Instant?
    #if DEBUG
        private(set) var latencyResponseCount = 0
    #endif

    init(
        availability: @escaping @Sendable () -> Bool = { SystemLanguageModel.default.availability == .available },
        generate: @escaping Generate = { prompt, prepared in
            let session = prepared ?? LanguageModelSession(instructions: CommandPromptBuilder.instructions())
            return try await session.respond(to: prompt).content
        }
    ) {
        self.availability = availability
        self.generate = generate
    }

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

    /// `nonisolated` because the underlying availability read is already
    /// synchronous and thread-safe (a `Sendable` singleton) — this lets callers
    /// check availability synchronously, e.g. before starting a recording,
    /// without needing to `await` the actor.
    nonisolated var isAvailable: Bool {
        availability()
    }

    func run(instruction: String, selectedText: String?) async -> CommandModelResult {
        let prepared = recordingWarmup?.session
        recordingWarmup = nil
        guard isAvailable else { return .unavailable }
        // Nothing to act on: there is no selection to rewrite and no spoken
        // instruction, so there is nothing for the model to produce either.
        guard !instruction.isEmpty else { return .emptyOutput }
        guard !Task.isCancelled else { return .cancelled }
        do {
            let prompt = CommandPromptBuilder.prompt(instruction: instruction, selectedText: selectedText)
            let content = try await generate(prompt, prepared)
            // A task cancelled while the model was answering must never deliver
            // its text to insertion or History, so the check comes before the
            // response is recorded as a success.
            guard !Task.isCancelled else { return .cancelled }
            lastResponseAt = ContinuousClock.now
            #if DEBUG
                latencyResponseCount += 1
            #endif
            let result = content.trimmingCharacters(in: .whitespacesAndNewlines)
            return result.isEmpty ? .emptyOutput : .succeeded(result)
        } catch {
            return Self.classify(error)
        }
    }

    /// Maps the framework's own error onto the outcome the UI can name honestly.
    ///
    /// macOS 26 throws the (now deprecated) `GenerationError`; macOS 27 adds
    /// `LanguageModelError`, so both spellings of "the text does not fit" are
    /// recognised instead of reporting a generic failure. Availability is
    /// checked separately with `isAvailable`, so an error here is never
    /// reported as `.unavailable`.
    nonisolated static func classify(_ error: any Error) -> CommandModelResult {
        if error is CancellationError || Task.isCancelled {
            return .cancelled
        }
        if #available(macOS 27.0, *), let modelError = error as? LanguageModelError,
           case .contextSizeExceeded = modelError {
            return .contextTooLong
        }
        if let generationError = error as? LanguageModelSession.GenerationError,
           case .exceededContextWindowSize = generationError {
            return .contextTooLong
        }
        Log.ai.warning("Command Mode failed: \(error.localizedDescription, privacy: .public)")
        return .failed(error.localizedDescription)
    }
}
