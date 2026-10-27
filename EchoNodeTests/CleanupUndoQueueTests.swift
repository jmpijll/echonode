@testable import EchoNode
import Testing

@MainActor
struct CleanupUndoQueueTests {
    // MARK: - Handing the pill on

    /// The language suggestion queues behind the undo button (see
    /// `DictationCoordinator.presentPostInsertion`).
    @Test func whatComesNextShowsOnceTheOfferLapsesOnItsOwn() async throws {
        let harness = try OfferHarness()
        var dismissedWhenHandedOver = -1
        try harness.offer.offer(#require(harness.pending(harness.capture()))) {
            dismissedWhenHandedOver = harness.dismissed
        }
        #expect(dismissedWhenHandedOver == -1, "nothing follows while the button is still up")

        while !harness.clock.hasSleepers {
            await Task.yield()
        }
        harness.clock.advance(by: CleanupUndoOffer.window)
        await harness.settle()

        #expect(dismissedWhenHandedOver == 1, "the undo pill is hidden before the next content appears")
    }

    @Test func undoingDropsWhatWouldHaveComeNext() throws {
        let harness = try OfferHarness()
        var handedOver = 0
        try harness.offer.offer(#require(harness.pending(harness.capture()))) { handedOver += 1 }

        harness.appState.requestCleanupUndo?()

        #expect(handedOver == 0, "the undo already answered the pill; nothing follows it")
    }

    @Test func withdrawingDropsWhatWouldHaveComeNext() async throws {
        let harness = try OfferHarness()
        var handedOver = 0
        try harness.offer.offer(#require(harness.pending(harness.capture()))) { handedOver += 1 }
        while !harness.clock.hasSleepers {
            await Task.yield()
        }

        harness.offer.withdraw()
        harness.clock.advance(by: CleanupUndoOffer.window)
        await harness.settle()

        #expect(handedOver == 0, "whatever took the pill over owns it now")
    }
}
