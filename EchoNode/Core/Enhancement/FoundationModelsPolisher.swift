import Foundation
import FoundationModels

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

/// AI-grade polish layered on top of the rule pipeline's output, using
/// Apple's on-device Foundation Models framework (macOS 26+).
///
/// The rule pipeline's output is never at risk — availability
/// is checked live on every call (never assumed), and any failure (model
/// unavailable, guardrail refusal, rate limit, anything) falls back to the
/// input text unchanged. A fresh `LanguageModelSession` is created per call
/// since each dictation is an independent rewrite, not a conversation.
actor FoundationModelsPolisher: DictationPolishing, DictationModelPrewarming {
    #if DEBUG
        private(set) var latencyResponseCount = 0
        private(set) var latencyRequestCount = 0

        /// Study whether refreshing one held session avoids repeated allocation.
        func latencyRepeatPrewarm(recordingID: UUID) {
            guard !Task.isCancelled, isAvailable else { return }
            guard recordingWarmup?.id == recordingID else {
                prewarm(recordingID: recordingID)
                return
            }
            recordingWarmup?.session.prewarm()
        }
    #endif

    #if POLISH_BENCH
        var benchCalls: [PolishBenchCall] = []
    #endif

    private var recordingWarmup: (id: UUID, session: LanguageModelSession)?

    func prewarm(recordingID: UUID) {
        guard !Task.isCancelled, isAvailable else { return }
        // Auto's detected language is unknown while speaking. Warm the model
        // without guessing instructions; polish still creates its own session.
        let session = LanguageModelSession(instructions: "")
        session.prewarm()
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
        // Release the speculative session on every demand path, including skips.
        recordingWarmup = nil
        guard PolishPromptBuilder.shouldAttempt(isAvailable: isAvailable, intensity: configuration.intensity, text: text) else {
            return text
        }
        #if POLISH_BENCH
            var trace = PolishBenchCall(input: text)
            let traceStart = ContinuousClock.now
            defer {
                let duration = traceStart.duration(to: .now).components
                trace.seconds = Double(duration.attoseconds) / 1e18 + Double(duration.seconds)
                benchCalls.append(trace)
            }
        #endif
        do {
            let instructions = PolishPromptBuilder.instructions(configuration: configuration)
            let prepared = await budgetedPrompt(text: text, context: context, configuration: configuration, instructions: instructions)
            guard let prepared else {
                #if POLISH_BENCH
                    trace.error = "contextBudget"
                #endif
                Log.ai.notice("Polish input exceeds the model context budget; keeping this group's pre-polish text")
                return text
            }
            let session = LanguageModelSession(instructions: instructions)
            let prompt = prepared.prompt
            let options = generationOptions(text: text, configuration: configuration)
            #if POLISH_BENCH
                trace.maximumResponseTokens = options.maximumResponseTokens
                if let tokens = prepared.tokens {
                    trace.estimatedInputTokens = tokens
                } else if #available(macOS 26.4, *) {
                    // Match the frozen control's instrumentation overhead. The
                    // actual app needs no tokenizer on the conservative fast path.
                    trace.estimatedInputTokens = try? await SystemLanguageModel.default.tokenCount(for: instructions + "\n" + prompt)
                }
            #endif
            guard !Task.isCancelled else { return text }
            #if DEBUG
                latencyRequestCount += 1
                let responseInterval = LatencySignposts.begin(.modelResponse)
                defer { LatencySignposts.end(.modelResponse, responseInterval) }
            #endif
            let response = try await session.respond(to: prompt, options: options)
            #if DEBUG
                latencyResponseCount += 1
            #endif
            #if POLISH_BENCH
                trace.raw = response.content
                if #available(macOS 27, *) {
                    trace.inputTokens = response.usage.input.totalTokenCount
                    trace.outputTokens = response.usage.output.totalTokenCount
                }
            #endif
            return cleanedResponse(response.content, fallback: text)
        } catch {
            #if POLISH_BENCH
                trace.error = String(describing: error)
            #endif
            Log.ai.warning("Foundation Models polish failed, using rule-pipeline output: \(error.localizedDescription, privacy: .public)")
            return text
        }
    }

    private func cleanedResponse(_ content: String, fallback: String) -> String {
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        let polished = PolishPromptBuilder.stripMarkdownArtifacts(PolishPromptBuilder.stripLeakedPreamble(trimmed))
        return polished.isEmpty ? fallback : polished
    }

    private func generationOptions(text: String, configuration: PolishPromptBuilder.Configuration) -> GenerationOptions {
        var options = GenerationOptions()
        if configuration.tone == .keepMyWords {
            options.samplingMode = .greedy
            options.maximumResponseTokens = PolishPromptBuilder.maximumResponseTokens(text: text, tone: configuration.tone)
        }
        return options
    }

    private func budgetedPrompt(
        text: String, context: String?, configuration: PolishPromptBuilder.Configuration, instructions: String
    ) async -> (prompt: String, tokens: Int?)? {
        let responseTokens = PolishBudget.responseAllowance(text: text, tone: configuration.tone)
        // Optional field context can be omitted, never dictated text or a
        // standing instruction. Without a tokenizer, UTF-8 bytes bound input.
        for fieldContext in [context, nil] {
            let prompt = PolishPromptBuilder.prompt(text: text, context: fieldContext, tone: configuration.tone)
            let combined = instructions + "\n" + prompt
            // The default model has at least the 26.x 4,096-token window.
            // A byte upper bound that fits there needs no tokenizer or model
            // metadata query. Larger prompts use the live window below.
            if PolishBudget.fits(inputTokens: combined.utf8.count, responseTokens: responseTokens, contextSize: 4096) {
                return (prompt, nil)
            }
            let model = SystemLanguageModel.default
            var tokens = combined.utf8.count
            if #available(macOS 26.4, *) {
                tokens = await (try? model.tokenCount(for: combined)) ?? tokens
            }
            if PolishBudget.fits(inputTokens: tokens, responseTokens: responseTokens, contextSize: model.contextSize) {
                return (prompt, tokens)
            }
            if fieldContext == nil {
                break
            }
        }
        return nil
    }
}
