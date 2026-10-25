@testable import EchoNode
import Foundation
import Testing

@MainActor
struct OnboardingEngineSelectorTests {
    private final class Recorder {
        var prepared: [TranscriptionEngineKind] = []
    }

    /// `settle` returns at once, so a start runs as soon as the test awaits
    /// it; a pick that was superseded first has been cancelled by then.
    private func makeSelector(_ recorder: Recorder) -> OnboardingEngineSelector {
        let suite = "test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return OnboardingEngineSelector(settings: SettingsStore(defaults: defaults), settle: {}) { kind in
            recorder.prepared.append(kind)
        }
    }

    @Test func selectingAnEngineStoresItAndStartsItsDownload() async {
        let recorder = Recorder()
        let selector = makeSelector(recorder)

        await selector.select(.whisper)?.value

        #expect(selector.settings.transcriptionEngine == .whisper)
        #expect(recorder.prepared == [.whisper])
    }

    /// The selector owns the download, so a quick Continue after selecting
    /// cannot cancel it the way a view-scoped task would.
    @Test func continueStartsThePendingPickWithoutWaiting() async {
        let recorder = Recorder()
        let selector = makeSelector(recorder)

        selector.select(.whisper)
        await selector.flushPending()?.value

        #expect(recorder.prepared == [.whisper])
    }

    @Test func flushWithNothingPendingStartsNothing() {
        let recorder = Recorder()
        let selector = makeSelector(recorder)

        let task = selector.flushPending()

        #expect(task == nil)
        #expect(recorder.prepared.isEmpty)
    }

    @Test func aSupersededPickNeverDownloads() async {
        let recorder = Recorder()
        let selector = makeSelector(recorder)

        let first = selector.select(.parakeet)
        let second = selector.select(.whisper)
        let third = selector.select(.appleSpeech)
        await first?.value
        await second?.value

        #expect(third == nil)
        #expect(selector.settings.transcriptionEngine == .appleSpeech)
        #expect(recorder.prepared.isEmpty)
    }

    @Test func onlyTheLastPickOfSeveralDownloads() async {
        let recorder = Recorder()
        let selector = makeSelector(recorder)

        let first = selector.select(.parakeet)
        let last = selector.select(.whisper)
        await first?.value
        await last?.value

        #expect(recorder.prepared == [.whisper])
    }

    @Test func enginesWithNothingToDownloadStartNothing() {
        let recorder = Recorder()
        let selector = makeSelector(recorder)

        let task = selector.select(.appleSpeech)

        #expect(task == nil)
        #expect(selector.settings.transcriptionEngine == .appleSpeech)
        #expect(recorder.prepared.isEmpty)
    }

    @Test func retryStartsAtOnceAndDropsAPendingPick() async {
        let recorder = Recorder()
        let selector = makeSelector(recorder)

        let pending = selector.select(.whisper)
        await selector.startNow(.parakeet)?.value
        await pending?.value

        #expect(recorder.prepared == [.parakeet])
    }
}
