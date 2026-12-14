@testable import EchoNode
import Foundation
import Testing

@MainActor struct RecordingTranscriptionTests {
    @Test func previewsContainTheEntireOrderedPrefixAndNeverOwnFinalAudio() async {
        var snapshots: [[Float]] = []
        let preview = RecordingTranscription(intervalSamples: 3) { samples in snapshots.append(samples) }
        let sink = preview.sampleSink
        sink([1, 2])
        sink([3])
        while snapshots.count < 1 {
            await Task.yield()
        }
        sink([4, 5, 6])
        while snapshots.count < 2 {
            await Task.yield()
        }
        await preview.finish()
        #expect(snapshots == [[1, 2, 3], [1, 2, 3, 4, 5, 6]])
        // A callback already handed to a capture tap cannot revive the task.
        sink([7, 8, 9])
        await Task.yield()
        #expect(snapshots.count == 2)
    }

    @Test func aStalledConsumerKeepsOnlyTheNewestBoundedBacklog() async {
        var snapshots: [[Float]] = []
        let preview = RecordingTranscription(intervalSamples: 1_000_000, backlogLimit: 2) { snapshots.append($0) }
        let sink = preview.sampleSink
        for value in 1 ... 5 {
            sink([Float(value)])
        }
        // No suspension between the yields, so none of them could be consumed
        // before the buffer decided what to keep.
        while preview.receivedSampleCount < 2 {
            await Task.yield()
        }
        #expect(preview.receivedSampleCount == 2, "only the newest chunks survive; memory stays bounded")
        #expect(snapshots.isEmpty, "no interval was crossed, so no preview was produced")
        await preview.finish()
    }

    @Test func releaseAndCancelDiscardQueuedPreviewsInsteadOfDrainingOldAudio() async {
        let gate = AttemptGate()
        var snapshots: [[Float]] = []
        let preview = RecordingTranscription(intervalSamples: 3) { samples in
            snapshots.append(samples)
            await gate.wait()
        }
        let sink = preview.sampleSink
        sink([1, 2, 3])
        while snapshots.isEmpty {
            await Task.yield()
        }
        sink([4, 5, 6])
        sink([7, 8, 9])
        preview.cancel()
        gate.release()
        await preview.finish()
        #expect(snapshots == [[1, 2, 3]])
    }

    @Test func aSlowDecoderSkipsStaleSnapshotsAndProcessesTheLatestCompletePrefix() async {
        let gate = AttemptGate()
        var snapshots: [[Float]] = []
        let preview = RecordingTranscription(intervalSamples: 3) { samples in
            snapshots.append(samples)
            if snapshots.count == 1 {
                await gate.wait()
            }
        }
        let sink = preview.sampleSink
        sink([1, 2, 3])
        while snapshots.isEmpty {
            await Task.yield()
        }
        sink([4, 5, 6])
        sink([7, 8, 9])
        while preview.receivedSampleCount < 9 {
            await Task.yield()
        }
        gate.release()
        while snapshots.count < 2 {
            await Task.yield()
        }
        await preview.finish()
        #expect(snapshots == [[1, 2, 3], [1, 2, 3, 4, 5, 6, 7, 8, 9]])
    }

    @Test func releaseKeepsTheActivePredictionButDoesNotDecodeQueuedPrefixes() async {
        let gate = AttemptGate()
        var snapshots: [[Float]] = []
        var predictionCompleted = false
        let preview = RecordingTranscription(intervalSamples: 3) { samples in
            snapshots.append(samples)
            await gate.wait()
            predictionCompleted = !Task.isCancelled
        }
        preview.sampleSink([1, 2, 3])
        while snapshots.isEmpty {
            await Task.yield()
        }
        preview.sampleSink([4, 5, 6])
        while preview.receivedSampleCount < 6 {
            await Task.yield()
        }
        var releaseBegan = false
        let release = Task {
            releaseBegan = true
            await preview.finish()
        }
        while !releaseBegan {
            await Task.yield()
        }
        gate.release()
        await release.value
        #expect(predictionCompleted, "A non-cancellable prediction can still supply exact final recognition")
        #expect(snapshots == [[1, 2, 3]])
    }

    @Test func aNewRecordingNeverInheritsAnOldCallbackOrSamples() async {
        var old: [[Float]] = []
        var fresh: [[Float]] = []
        let first = RecordingTranscription(intervalSamples: 2) { old.append($0) }
        let oldSink = first.sampleSink
        oldSink([1])
        await first.finish()
        let second = RecordingTranscription(intervalSamples: 2) { fresh.append($0) }
        oldSink([99, 99])
        second.sampleSink([2, 3])
        while fresh.isEmpty {
            await Task.yield()
        }
        await second.finish()
        #expect(old.isEmpty)
        #expect(fresh == [[2, 3]])
    }
}
