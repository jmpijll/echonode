@testable import EchoNode
import Foundation
import FoundationModels
import Testing

struct CommandModelSessionTests {
    private struct StubError: Error, LocalizedError, Sendable {
        let message: String

        var errorDescription: String? {
            message
        }
    }

    /// A session with no Apple Intelligence behind it: only the injected
    /// response runs, so the mapping is exercised for real without the model.
    private func session(available: Bool = true, output: String = "Rewritten text") -> CommandModelSession {
        CommandModelSession(availability: { available }, generate: { _, _ in output })
    }

    private func failingSession(available: Bool = true, with makeError: @escaping @Sendable () -> any Error) -> CommandModelSession {
        CommandModelSession(availability: { available }, generate: { _, _ in throw makeError() })
    }

    @Test func aFreshProcessCanPrepareItsFirstCommand() {
        #expect(CommandModelSession.shouldPrewarm(lastResponseAt: nil, now: ContinuousClock.now))
    }

    @Test func completedResponseSkipsRepeatedWarmPreparationUntilIdle() {
        let completedAt = ContinuousClock.now
        #expect(!CommandModelSession.shouldPrewarm(lastResponseAt: completedAt, now: completedAt))
        #expect(!CommandModelSession.shouldPrewarm(lastResponseAt: completedAt, now: completedAt.advanced(by: .milliseconds(9900))))
        #expect(CommandModelSession.shouldPrewarm(lastResponseAt: completedAt, now: completedAt.advanced(by: .seconds(10))))
        #expect(CommandModelSession.shouldPrewarm(lastResponseAt: completedAt, now: completedAt.advanced(by: .seconds(120))))
    }

    @Test func successfulResponseIsTrimmed() async {
        let result = await session(output: "\n  Rewritten text \n").run(instruction: "Make it shorter", selectedText: "text")
        #expect(result == .succeeded("Rewritten text"))
    }

    @Test func anUnavailableModelIsTheOnlyUnavailableOutcome() async {
        #expect(await failingSession(available: false, with: { CancellationError() }).run(
            instruction: "Make it shorter", selectedText: "text"
        ) == .unavailable)
    }

    @Test func anEmptyInstructionIsNotReportedAsUnavailability() async {
        let result = await session().run(instruction: "", selectedText: "text")
        #expect(result == .emptyOutput)
    }

    @Test func aWhitespaceOnlyResponseIsReportedAsEmptyOutput() async {
        #expect(await session(output: "  \n\t ").run(instruction: "Make it shorter", selectedText: "text") == .emptyOutput)
    }

    @Test func aContextWindowOverflowIsReportedAsTooLong() async {
        let result = await failingSession {
            LanguageModelSession.GenerationError.exceededContextWindowSize(.init(debugDescription: "too many tokens"))
        }.run(instruction: "Summarise", selectedText: String(repeating: "word ", count: 20000))
        #expect(result == .contextTooLong)
    }

    @available(macOS 27.0, *)
    @Test func theReplacementContextErrorIsAlsoRecognised() async {
        let result = await failingSession {
            LanguageModelError.contextSizeExceeded(.init(contextSize: 4096, tokenCount: 9000, debugDescription: "too many"))
        }.run(instruction: "Summarise", selectedText: "text")
        #expect(result == .contextTooLong)
    }

    @Test func aGuardrailViolationIsStillAFailure() async {
        let result = await failingSession {
            LanguageModelSession.GenerationError.guardrailViolation(.init(debugDescription: "violation"))
        }.run(instruction: "Make it shorter", selectedText: "text")
        guard case .failed = result else {
            Issue.record("A guardrail violation must not claim unavailability or a context overflow")
            return
        }
    }

    @Test func cancellationIsReportedAsCancelled() async {
        #expect(await failingSession { CancellationError() }.run(
            instruction: "Make it shorter", selectedText: "text"
        ) == .cancelled)
    }

    /// A cancelled task never reaches the model, so no prompt is ever generated
    /// for it.
    @Test func aTaskCancelledBeforeGenerationNeverCallsTheModel() async {
        let recorder = GenerationRecorder()
        let session = CommandModelSession(availability: { true }, generate: { _, _ in
            await recorder.recordCall()
            return "Rewritten text"
        })
        let run = Task { () -> CommandModelResult in
            withUnsafeCurrentTask { $0?.cancel() }
            return await session.run(instruction: "Make it shorter", selectedText: "text")
        }
        #expect(await run.value == .cancelled)
        #expect(await recorder.calls == 0)
    }

    /// A task cancelled while the model is answering must never deliver that
    /// answer to insertion or History.
    @Test func aTaskCancelledWhileTheModelAnswersNeverSucceeds() async {
        let session = CommandModelSession(availability: { true }, generate: { _, _ in
            withUnsafeCurrentTask { $0?.cancel() }
            return "Rewritten text"
        })
        let run = Task { () -> CommandModelResult in
            await session.run(instruction: "Make it shorter", selectedText: "text")
        }
        #expect(await run.value == .cancelled)
        #if DEBUG
            // The response was never recorded as a fresh demand response.
            #expect(await session.latencyResponseCount == 0)
        #endif
    }

    @Test func otherFailuresKeepTheFrameworksDescription() async {
        #expect(await failingSession { StubError(message: "The model refused.") }.run(
            instruction: "Make it shorter", selectedText: "text"
        ) == .failed("The model refused."))
    }
}

/// Counts model calls, so a test can prove a cancelled task never reached the
/// response closure.
private actor GenerationRecorder {
    private(set) var calls = 0

    func recordCall() {
        calls += 1
    }
}
