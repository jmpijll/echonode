import ApplicationServices
@testable import EchoNode
import Foundation
import Testing

/// The edges of what `CorrectionLearner` may read: whose field it is, and what
/// else the app is doing.
@MainActor
struct CorrectionLearnerBoundaryTests {
    @Test(arguments: [AppPhase.recording, .generating, .transcribingFile, .enrollingVoice, .recoveringRecording])
    func anyOtherWorkStartingEndsTheSessionForGood(phase: AppPhase) async throws {
        let harness = try LearnerHarness()
        harness.begin()
        await harness.tick()
        let reads = harness.platform.snapshotRequests.count

        #expect(harness.appState.transition(to: phase))
        #expect(!harness.learner.isWatching)
        // Finishing that work returns the app to idle; the old session must not come back.
        #expect(harness.appState.transition(to: .idle))
        harness.userEdits(to: "Tell John about the meeting")
        await harness.ticks(4)

        #expect(harness.platform.snapshotRequests.count == reads)
        #expect(harness.learnedWords.isEmpty)
        #expect(!harness.learner.isWatching)
    }

    @Test func aDictationThatIsCancelledAfterStartingStillEndsTheEarlierSession() async throws {
        let harness = try LearnerHarness()
        harness.begin()
        await harness.tick()
        let reads = harness.platform.snapshotRequests.count

        harness.appState.transition(to: .recording)
        harness.appState.transition(to: .idle) // Esc: nothing was transcribed or inserted
        harness.userEdits(to: "Tell John about the meeting")
        await harness.ticks(4)

        #expect(harness.platform.snapshotRequests.count == reads)
        #expect(harness.learnedWords.isEmpty)
    }

    @Test func theInsertionFinishingBackToIdleDoesNotEndTheSession() async throws {
        let harness = try LearnerHarness()
        harness.appState.transition(to: .recording)
        harness.appState.transition(to: .transcribing)
        harness.appState.transition(to: .inserting)
        harness.begin() // the coordinator starts it while still inserting
        harness.appState.transition(to: .idle)

        #expect(harness.learner.isWatching)
        harness.userEdits(to: "Tell John about the meeting")
        await harness.ticks(3)
        #expect(harness.learnedWords == ["John"])
    }

    @Test func aReplacementSessionStartsOnlyFromANewInsertion() throws {
        let harness = try LearnerHarness()
        harness.begin()
        harness.appState.transition(to: .recording)
        harness.appState.transition(to: .idle)
        #expect(!harness.learner.isWatching)

        harness.begin()
        #expect(harness.learner.isWatching)
    }

    @Test func anElementOwnedByEchoNodeIsNeverWatchedEvenIfAnotherAppIsFrontmost() async throws {
        let harness = try LearnerHarness()
        // The scratchpad holds keyboard focus while the other app is still reported frontmost.
        harness.platform.elementProcessID = FakeInsertionPlatform.echoNodeProcessID

        harness.begin()
        await harness.ticks(3)

        #expect(!harness.learner.isWatching)
        #expect(harness.platform.snapshotRequests.isEmpty)
    }

    @Test func anElementWhoseOwnerCannotBeToldIsNeverWatched() async throws {
        let harness = try LearnerHarness()
        harness.platform.elementProcessID = nil

        harness.begin()
        await harness.ticks(2)

        #expect(!harness.learner.isWatching)
        #expect(harness.platform.snapshotRequests.isEmpty)
    }

    @Test func aSessionEndsWithoutAReadIfTheElementTurnsOutToBeEchoNodes() async throws {
        let harness = try LearnerHarness()
        harness.begin()
        await harness.tick()
        let reads = harness.platform.snapshotRequests.count

        harness.platform.elementProcessID = FakeInsertionPlatform.echoNodeProcessID
        await harness.ticks(3)

        #expect(harness.platform.snapshotRequests.count == reads)
        #expect(!harness.learner.isWatching)
    }
}
