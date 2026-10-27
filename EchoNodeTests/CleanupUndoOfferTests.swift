import ApplicationServices
@testable import EchoNode
import Foundation
import SwiftData
import Testing

@MainActor
private final class FakeUndoShortcut: UndoShortcutArming {
    var onTrigger: (() -> Void)?
    private(set) var isArmed = false
    func arm() {
        isArmed = true
    }

    func disarm() {
        isArmed = false
    }

    func press() {
        if isArmed {
            onTrigger?()
        }
    }
}

@MainActor
private final class OfferHarness {
    let appState = AppState()
    let platform = FakeInsertionPlatform(frontmostBundleID: "com.app", pasteboardString: "clipboard")
    let shortcut = FakeUndoShortcut()
    let clock = ManualClock()
    let container: ModelContainer
    let history: HistoryStore
    private(set) var presented = 0
    private(set) var dismissed = 0
    private(set) var flashes: [HUDFlash] = []
    private(set) var offer: CleanupUndoOffer!
    private let element = AXUIElementCreateSystemWide()

    init() throws {
        container = try ModelContainer(for: DictationHistoryEntry.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        history = HistoryStore(context: container.mainContext)
        platform.field = FieldSnapshot(text: "Hi. ", selection: NSRange(location: 4, length: 0))
        offer = CleanupUndoOffer(
            appState: appState, undoer: CleanupUndoer(
                platform: platform,
                ownBundleID: "com.echonode",
                ownProcessID: FakeInsertionPlatform.echoNodeProcessID
            ), history: history,
            shortcut: shortcut, clock: clock,
            present: { [unowned self] in presented += 1 }, dismissPill: { [unowned self] in dismissed += 1 },
            flash: { [unowned self] in flashes.append($0) }
        )
    }

    func capture(raw: String = "um hello world", polished: String = "Hello world.", pressEnter: Bool = false) -> CapturedDictation {
        CapturedDictation(
            transcript: polished, rawTranscript: raw, duration: 2, shouldPressEnter: pressEnter, engine: .parakeet, tokenTimings: nil
        )
    }

    func entry(for capture: CapturedDictation) -> DictationHistoryEntry {
        history.record(
            text: capture.transcript, rawText: capture.rawTranscript, targetAppBundleID: "com.app", duration: 2, engine: "parakeet"
        )
    }

    /// Runs the insertion the way the coordinator brackets it: read the field,
    /// let the delivery put the text into it (when it lands in this field),
    /// then ask for the offer.
    func pending(
        _ capture: CapturedDictation, delivery: InsertionDelivery = .delivered(via: .accessibility),
        landsInThisField: Bool = true, entry: DictationHistoryEntry? = nil
    ) -> PendingCleanupUndo? {
        let target = offer.targetBeforeInserting(capture, element: element, bundleID: "com.app")
        if landsInThisField, delivery.succeeded {
            _ = platform.setSelectedText(capture.transcript, on: element)
        }
        let anchor = offer.anchor(for: capture, delivery: delivery, target: target)
        return offer.pending(for: capture, delivery: delivery, anchor: anchor, entry: entry)
    }

    func settle() async {
        for _ in 0 ..< 5 {
            await Task.yield()
        }
    }
}

@MainActor
struct CleanupUndoOfferTests {
    // MARK: - Eligibility

    @Test func offersWhenCleanupChangedTheText() throws {
        let harness = try OfferHarness()
        let pending = harness.pending(harness.capture())
        #expect(pending?.rawText == "um hello world")
        #expect(pending?.anchor != nil)
    }

    @Test func offersNothingWhenCleanupChangedNothing() throws {
        let harness = try OfferHarness()
        #expect(harness.pending(harness.capture(raw: "Hello world.")) == nil)
        #expect(harness.pending(harness.capture(raw: "")) == nil)
    }

    @Test func offersNothingWhenTheTextNeverLanded() throws {
        let harness = try OfferHarness()
        #expect(harness.pending(harness.capture(), delivery: .failed) == nil)
        #expect(harness.pending(harness.capture(), delivery: .inProcess) == nil)
        #expect(harness.pending(harness.capture(), delivery: .delivered(via: nil)) == nil)
    }

    @Test func offersNothingWhenReturnWasPressedAfterTheText() throws {
        let harness = try OfferHarness()
        #expect(harness.pending(harness.capture(pressEnter: true)) == nil)
    }

    @Test func aPastedInsertionStillGetsAnOfferEvenWhenItCannotBeVerified() throws {
        let harness = try OfferHarness()
        harness.platform.field = nil
        let pending = harness.pending(harness.capture(), delivery: .delivered(via: .clipboardPaste))
        #expect(pending != nil)
        #expect(pending?.anchor == nil)
    }

    @Test func aPasteThatLandedInAnotherFieldCanOnlyCopy() throws {
        let harness = try OfferHarness()
        // The pinned field already ends with the same words as the dictation.
        harness.platform.field = FieldSnapshot(text: "Hello world.", selection: NSRange(location: 12, length: 0))
        let pending = harness.pending(harness.capture(), delivery: .delivered(via: .clipboardPaste), landsInThisField: false)
        #expect(pending != nil)
        #expect(pending?.anchor == nil)
    }

    @Test func readsTheFieldBeforeInsertingOnlyWhenThereIsSomethingToUndo() throws {
        let harness = try OfferHarness()
        let element = AXUIElementCreateSystemWide()
        func read(_ capture: CapturedDictation) -> FieldSnapshot? {
            harness.offer.targetBeforeInserting(capture, element: element, bundleID: "com.app").before
        }
        #expect(read(harness.capture()) != nil)
        #expect(read(harness.capture(raw: "Hello world.")) == nil)
        #expect(read(harness.capture(pressEnter: true)) == nil)
    }

    // MARK: - Reading the field for learning

    @Test func theFieldIsReadForLearningEvenWhenNothingChangedButNeverAfterReturn() throws {
        let harness = try OfferHarness()
        let element = AXUIElementCreateSystemWide()
        let unchanged = harness.capture(raw: "Hello world.")

        let plain = harness.offer.targetBeforeInserting(unchanged, element: element, bundleID: "com.app")
        let learning = harness.offer.targetBeforeInserting(unchanged, element: element, bundleID: "com.app", alsoRead: true)
        let submitted = harness.offer.targetBeforeInserting(
            harness.capture(raw: "Hello world.", pressEnter: true), element: element, bundleID: "com.app", alsoRead: true
        )

        #expect(plain.before == nil)
        #expect(learning.before != nil)
        #expect(submitted.before == nil)
    }

    @Test func anAnchorExistsForAnUnchangedDictationButNoOfferDoes() throws {
        let harness = try OfferHarness()
        let capture = harness.capture(raw: "Hello world.")
        let element = AXUIElementCreateSystemWide()
        let target = harness.offer.targetBeforeInserting(capture, element: element, bundleID: "com.app", alsoRead: true)
        _ = harness.platform.setSelectedText(capture.transcript, on: element)
        let delivery = InsertionDelivery.delivered(via: .accessibility)

        #expect(harness.offer.anchor(for: capture, delivery: delivery, target: target) != nil)
        #expect(harness.offer.pending(for: capture, delivery: delivery, anchor: nil, entry: nil) == nil)
        #expect(harness.offer.anchor(for: capture, delivery: .failed, target: target) == nil)
        #expect(harness.offer.anchor(for: capture, delivery: .inProcess, target: target) == nil)
    }

    @Test func aSuccessfulUndoTellsTheLearnerButARefusedOneDoesNot() throws {
        let harness = try OfferHarness()
        var restored = 0
        harness.offer.onRestored = { restored += 1 }

        try harness.offer.offer(#require(harness.pending(harness.capture())))
        harness.platform.frontmostBundleID = "com.other"
        harness.appState.requestCleanupUndo?()
        #expect(restored == 0)

        harness.platform.frontmostBundleID = "com.app"
        try harness.offer.offer(#require(harness.pending(harness.capture())))
        harness.appState.requestCleanupUndo?()
        #expect(restored == 1)
    }

    // MARK: - Offering and performing

    @Test func offeringShowsThePillAndArmsTheShortcut() throws {
        let harness = try OfferHarness()
        try harness.offer.offer(#require(harness.pending(harness.capture())))

        #expect(harness.presented == 1)
        #expect(harness.appState.requestCleanupUndo != nil)
        #expect(harness.shortcut.isArmed)
    }

    @Test func theButtonRestoresTheRawTextAndRecordsItInHistory() throws {
        let harness = try OfferHarness()
        let capture = harness.capture()
        let entry = harness.entry(for: capture)
        try harness.offer.offer(#require(harness.pending(capture, entry: entry)))

        harness.appState.requestCleanupUndo?()

        #expect(harness.platform.field?.text == "Hi. um hello world")
        #expect(entry.cleanupUndone)
        #expect(entry.text == "um hello world")
        #expect(entry.rawText == "um hello world")
        #expect(harness.flashes == [.cleanupUndone])
        #expect(harness.appState.requestCleanupUndo == nil)
        #expect(!harness.shortcut.isArmed)
    }

    @Test func theShortcutDoesTheSameAsTheButton() throws {
        let harness = try OfferHarness()
        try harness.offer.offer(#require(harness.pending(harness.capture())))

        harness.shortcut.press()

        #expect(harness.platform.field?.text == "Hi. um hello world")
        #expect(harness.flashes == [.cleanupUndone])
    }

    @Test func aRefusedUndoCopiesAndLeavesHistoryAlone() throws {
        let harness = try OfferHarness()
        let capture = harness.capture()
        let entry = harness.entry(for: capture)
        try harness.offer.offer(#require(harness.pending(capture, entry: entry)))
        harness.platform.frontmostBundleID = "com.other"

        harness.shortcut.press()

        #expect(harness.platform.field?.text == "Hi. Hello world.")
        #expect(harness.platform.pasteboardString == "um hello world")
        #expect(!entry.cleanupUndone)
        #expect(entry.text == "Hello world.")
        #expect(harness.flashes == [.undoCopiedToClipboard])
    }

    @Test func aSecondRequestDoesNothing() throws {
        let harness = try OfferHarness()
        try harness.offer.offer(#require(harness.pending(harness.capture())))
        let undo = harness.appState.requestCleanupUndo

        undo?()
        undo?()

        #expect(harness.flashes.count == 1)
        #expect(harness.platform.accessibilityWrites == ["Hello world.", "um hello world"])
    }

    @Test func theButtonDoesNothingWhileAnotherCycleIsRunning() throws {
        let harness = try OfferHarness()
        try harness.offer.offer(#require(harness.pending(harness.capture())))
        let undo = harness.appState.requestCleanupUndo
        harness.appState.transition(to: .recording)

        undo?()

        #expect(harness.platform.accessibilityWrites == ["Hello world."])
        #expect(harness.flashes.isEmpty)
    }

    // MARK: - Ending the offer

    @Test func theOfferLapsesAfterItsWindow() async throws {
        let harness = try OfferHarness()
        try harness.offer.offer(#require(harness.pending(harness.capture())))
        while !harness.clock.hasSleepers {
            await Task.yield()
        }

        harness.clock.advance(by: CleanupUndoOffer.window)
        await harness.settle()

        #expect(harness.dismissed == 1)
        #expect(harness.appState.requestCleanupUndo == nil)
        #expect(!harness.shortcut.isArmed)
        harness.shortcut.press()
        #expect(harness.platform.accessibilityWrites == ["Hello world."])
    }

    @Test func aLapsedOfferLeavesAnActiveRecordingsPanelAlone() async throws {
        let harness = try OfferHarness()
        try harness.offer.offer(#require(harness.pending(harness.capture())))
        while !harness.clock.hasSleepers {
            await Task.yield()
        }
        harness.appState.transition(to: .recording)

        harness.clock.advance(by: CleanupUndoOffer.window)
        await harness.settle()

        #expect(harness.dismissed == 0)
    }

    @Test func aNewRecordingWithdrawsTheOffer() throws {
        let harness = try OfferHarness()
        try harness.offer.offer(#require(harness.pending(harness.capture())))

        harness.offer.withdraw()

        #expect(!harness.offer.isOffering)
        #expect(harness.appState.requestCleanupUndo == nil)
        #expect(!harness.shortcut.isArmed)
        #expect(harness.dismissed == 0, "the new recording takes the panel over itself")
    }

    @Test(arguments: [AppPhase.recording, .transcribingFile, .generating, .enrollingVoice])
    func anotherActivityStartingEndsTheOfferAtOnce(phase: AppPhase) throws {
        let harness = try OfferHarness()
        try harness.offer.offer(#require(harness.pending(harness.capture())))
        let undo = harness.appState.requestCleanupUndo

        #expect(harness.appState.transition(to: phase))

        #expect(!harness.offer.isOffering)
        #expect(!harness.shortcut.isArmed)
        #expect(harness.appState.requestCleanupUndo == nil)
        // Whatever finishes next must not bring the stale offer back to life.
        harness.appState.transition(to: .idle)
        harness.shortcut.press()
        undo?()
        #expect(harness.platform.accessibilityWrites == ["Hello world."])
        #expect(harness.flashes.isEmpty)
    }

    @Test func theHUDBeingTakenOverEndsTheOffer() throws {
        let harness = try OfferHarness()
        try harness.offer.offer(#require(harness.pending(harness.capture())))

        // What HUDPanelController.onTakeover does for a flash, a review or a hide.
        harness.offer.withdraw()
        harness.shortcut.press()

        #expect(!harness.offer.isOffering)
        #expect(harness.platform.accessibilityWrites == ["Hello world."])
    }

    @Test func aNewOfferReplacesTheOldOne() throws {
        let harness = try OfferHarness()
        try harness.offer.offer(#require(harness.pending(harness.capture(raw: "first raw"))))
        try harness.offer.offer(#require(harness.pending(harness.capture(raw: "second raw"))))

        harness.appState.requestCleanupUndo?()

        #expect(harness.platform.accessibilityWrites.last == "second raw")
    }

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
