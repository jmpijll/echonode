@testable import EchoNode
import Foundation
import Testing

@MainActor
struct OnboardingEngineSelectorTests {
    private final class Recorder {
        var prepared: [TranscriptionEngineKind] = []
    }

    private func makeSelector(_ recorder: Recorder) -> OnboardingEngineSelector {
        let suite = "test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return OnboardingEngineSelector(settings: SettingsStore(defaults: defaults)) { kind in
            recorder.prepared.append(kind)
        }
    }

    @Test func selectingAnEngineStoresItAndStartsItsDownloadImmediately() async {
        let recorder = Recorder()
        let selector = makeSelector(recorder)

        await selector.select(.whisper)?.value

        #expect(selector.settings.transcriptionEngine == .whisper)
        #expect(recorder.prepared == [.whisper])
    }

    /// The download must not depend on the step view staying alive: the
    /// selector owns it, so a quick Continue after selecting cannot cancel it.
    @Test func theDownloadStartsEvenIfTheCallerNeverWaits() async {
        let recorder = Recorder()
        let selector = makeSelector(recorder)

        let task = selector.select(.parakeet)
        await task?.value

        #expect(recorder.prepared == [.parakeet])
    }

    @Test func enginesWithNothingToDownloadStartNothing() {
        let recorder = Recorder()
        let selector = makeSelector(recorder)

        let task = selector.select(.appleSpeech)

        #expect(task == nil)
        #expect(selector.settings.transcriptionEngine == .appleSpeech)
        #expect(recorder.prepared.isEmpty)
    }

    @Test func retryPreparesTheSameEngineAgain() async {
        let recorder = Recorder()
        let selector = makeSelector(recorder)

        await selector.startPreparing(.parakeet)?.value
        await selector.startPreparing(.parakeet)?.value

        #expect(recorder.prepared == [.parakeet, .parakeet])
    }
}
