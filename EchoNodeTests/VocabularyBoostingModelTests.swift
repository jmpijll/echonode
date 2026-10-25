@testable import EchoNode
import Testing

/// A loaded `VocabularyBoostingModel.Loaded` needs real CoreML models and a
/// tokenizer file, so only the failure/retry/dedup behavior is exercised
/// here. The success path of this class's publish/readiness logic has no
/// automated coverage: `Tools/ValidationHarness` loads the SDK components
/// itself and never goes through `VocabularyBoostingModel`.
@MainActor
struct VocabularyBoostingModelTests {
    private struct LoadFailure: Error {}

    private final class LoadCounter {
        var calls = 0
    }

    @Test func failedLoadLeavesTheModelUnreadyAndWithoutAnyComponent() async {
        let model = VocabularyBoostingModel(load: { throw LoadFailure() })

        await model.prepare()

        #expect(!model.isReady)
        #expect(model.ctcModels == nil)
        #expect(model.spotter == nil)
        #expect(model.tokenizer == nil)
        guard case .failed = model.status else {
            Issue.record("expected a failed status, got \(model.status)")
            return
        }
    }

    @Test func prepareAfterAFailedLoadAttemptsTheLoadAgain() async {
        let counter = LoadCounter()
        let model = VocabularyBoostingModel(load: {
            counter.calls += 1
            throw LoadFailure()
        })

        await model.prepare()
        await model.prepare()

        #expect(counter.calls == 2)
    }

    @Test func concurrentPreparesShareOneLoad() async {
        let counter = LoadCounter()
        let model = VocabularyBoostingModel(load: {
            counter.calls += 1
            await Task.yield()
            throw LoadFailure()
        })

        async let first: Void = model.prepare()
        async let second: Void = model.prepare()
        _ = await (first, second)

        #expect(counter.calls == 1)
    }
}
