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
        platform.field = FieldSnapshot(text: "Hello world.", selection: NSRange(location: 12, length: 0))
        offer = CleanupUndoOffer(
            appState: appState, undoer: CleanupUndoer(platform: platform, ownBundleID: "com.echonode"), history: history,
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

    func pending(
        _ capture: CapturedDictation, delivery: InsertionDelivery = .delivered(via: .accessibility), entry: DictationHistoryEntry? = nil
    ) -> PendingCleanupUndo? {
        offer.pending(for: capture, delivery: delivery, element: element, bundleID: "com.app", entry: entry)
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

        #expect(harness.platform.field?.text == "um hello world")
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

        #expect(harness.platform.field?.text == "um hello world")
        #expect(harness.flashes == [.cleanupUndone])
    }

    @Test func aRefusedUndoCopiesAndLeavesHistoryAlone() throws {
        let harness = try OfferHarness()
        let capture = harness.capture()
        let entry = harness.entry(for: capture)
        try harness.offer.offer(#require(harness.pending(capture, entry: entry)))
        harness.platform.frontmostBundleID = "com.other"

        harness.shortcut.press()

        #expect(harness.platform.field?.text == "Hello world.")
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
        #expect(harness.platform.accessibilityWrites == ["um hello world"])
    }

    @Test func nothingHappensWhileAnotherCycleIsRunning() throws {
        let harness = try OfferHarness()
        try harness.offer.offer(#require(harness.pending(harness.capture())))
        harness.appState.transition(to: .recording)

        harness.shortcut.press()

        #expect(harness.platform.accessibilityWrites.isEmpty)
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
        #expect(harness.platform.accessibilityWrites.isEmpty)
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

    @Test func aNewOfferReplacesTheOldOne() throws {
        let harness = try OfferHarness()
        try harness.offer.offer(#require(harness.pending(harness.capture(raw: "first raw"))))
        try harness.offer.offer(#require(harness.pending(harness.capture(raw: "second raw"))))

        harness.appState.requestCleanupUndo?()

        #expect(harness.platform.accessibilityWrites == ["second raw"])
    }
}
