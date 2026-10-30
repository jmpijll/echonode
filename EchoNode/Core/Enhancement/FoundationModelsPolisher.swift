import Foundation
import FoundationModels
import Observation

/// The polish step as `DictationEnhancer` sees it — a seam so tests can record
/// what reaches polish without the on-device model.
nonisolated protocol DictationPolishing: Sendable {
    /// Whether the model can run right now; asked live, never cached.
    var isAvailable: Bool { get }
    func polish(_ text: String, context: String?, configuration: PolishPromptBuilder.Configuration) async -> String
}

/// Recording-scoped warming, separate from inference so lifecycle tests need no model.
nonisolated protocol DictationModelPrewarming: Sendable {
    var isAvailable: Bool { get }
    func prewarm(recordingID: UUID) async
    func discardPrewarm(recordingID: UUID) async
}

/// Activity-scoped model-only retention, independently releasable from recording preparation.
nonisolated protocol PolishModelKeepingWarm: Sendable {
    var isAvailable: Bool { get }
    @MainActor func observeAvailability(_ onChange: @escaping @Sendable () -> Void)
    func refreshWarmSession(activityID: UUID) async
    func releaseWarmSession(activityID: UUID) async
}

/// AI-grade polish layered on top of the rule pipeline's output, using
/// Apple's on-device Foundation Models framework (macOS 26+).
///
/// The rule pipeline's output is never at risk — availability
/// is checked live on every call (never assumed), and any failure (model
/// unavailable, guardrail refusal, rate limit, anything) falls back to the
/// input text unchanged. A fresh `LanguageModelSession` is created per call
/// since each dictation is an independent rewrite, not a conversation.
actor FoundationModelsPolisher: DictationPolishing, DictationModelPrewarming, PolishModelKeepingWarm {
    #if DEBUG
        private(set) var latencyResponseCount = 0
        private(set) var latencyWarmRefreshCount = 0
        private(set) var latencyRecordingPrewarmCount = 0

        func latencyRepeatPrewarm(recordingID: UUID) {
            guard !Task.isCancelled, isAvailable else { return }
            guard recordingWarmup?.id == recordingID else {
                prewarm(recordingID: recordingID)
                return
            }
            recordingWarmup?.session.prewarm()
        }
    #endif

    @MainActor func observeAvailability(_ onChange: @escaping @Sendable () -> Void) {
        withObservationTracking {
            _ = SystemLanguageModel.default.availability
        } onChange: { onChange() }
    }

    private var activityWarmup: (id: UUID, session: LanguageModelSession)?

    /// This empty session is never used for generation or recording preparation.
    func refreshWarmSession(activityID: UUID) {
        guard !Task.isCancelled, isAvailable else { return }
        if activityWarmup?.id != activityID {
            activityWarmup = (activityID, LanguageModelSession(instructions: ""))
        }
        activityWarmup?.session.prewarm()
        #if DEBUG
            latencyWarmRefreshCount += 1
        #endif
    }

    func releaseWarmSession(activityID: UUID) {
        guard activityWarmup?.id == activityID else { return }
        activityWarmup = nil
    }

    private var recordingWarmup: (id: UUID, session: LanguageModelSession)?

    func prewarm(recordingID: UUID) {
        guard !Task.isCancelled, isAvailable else { return }
        // Auto's detected language is unknown while speaking. Warm the model
        // without guessing instructions; polish still creates its own session.
        let session = LanguageModelSession(instructions: "")
        session.prewarm()
        #if DEBUG
            latencyRecordingPrewarmCount += 1
        #endif
        recordingWarmup = (recordingID, session)
    }

    func discardPrewarm(recordingID: UUID) {
        guard recordingWarmup?.id == recordingID else { return }
        recordingWarmup = nil
    }

    /// `nonisolated` — see `CommandModelSession.isAvailable`.
    nonisolated var isAvailable: Bool {
        SystemLanguageModel.default.availability == .available
    }

    /// `configuration` — see `PolishPromptBuilder.Configuration` — is
    /// resolved by the caller rather than taking each field as its own
    /// parameter here, to keep this parameter list short.
    func polish(
        _ text: String,
        context: String?,
        configuration: PolishPromptBuilder.Configuration
    ) async -> String {
        // Hand resources to the fresh generation session on every demand path,
        // including skips. The next idle refresh creates a new retained warmup.
        recordingWarmup = nil
        activityWarmup = nil
        guard PolishPromptBuilder.shouldAttempt(isAvailable: isAvailable, intensity: configuration.intensity, text: text) else {
            return text
        }
        do {
            let session = LanguageModelSession(instructions: PolishPromptBuilder.instructions(configuration: configuration))
            let prompt = PolishPromptBuilder.prompt(text: text, context: context, tone: configuration.tone)
            var options = GenerationOptions()
            if configuration.tone == .keepMyWords {
                options.samplingMode = .greedy
                options.maximumResponseTokens = PolishPromptBuilder.maximumResponseTokens(text: text, tone: configuration.tone)
            }
            let response = try await session.respond(to: prompt, options: options)
            #if DEBUG
                latencyResponseCount += 1
            #endif
            let trimmed = response.content.trimmingCharacters(in: .whitespacesAndNewlines)
            let polished = PolishPromptBuilder.stripMarkdownArtifacts(PolishPromptBuilder.stripLeakedPreamble(trimmed))
            return polished.isEmpty ? text : polished
        } catch {
            Log.ai.warning("Foundation Models polish failed, using rule-pipeline output: \(error.localizedDescription, privacy: .public)")
            return text
        }
    }
}
