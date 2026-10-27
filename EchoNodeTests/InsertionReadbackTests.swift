import ApplicationServices
@testable import EchoNode
import Foundation
import SwiftData
import Testing

/// The order of reads around an insertion: nothing is read for word learning
/// unless every gate holds, before the first read and again after delivery.
@MainActor
private final class ReadbackHarness {
    static let bundleID = "com.app"
    let platform = FakeInsertionPlatform(frontmostBundleID: bundleID, pasteboardString: "clipboard")
    let appState = AppState()
    let element = AXUIElementCreateSystemWide()
    let container: ModelContainer
    let vocabulary: VocabularyStore
    var learningEnabled = true
    var disabledApps: Set<String> = []
    private(set) var learner: CorrectionLearner!
    private(set) var readback: InsertionReadback!

    init() throws {
        container = try ModelContainer(
            for: VocabularyTerm.self, DictationHistoryEntry.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        vocabulary = VocabularyStore(context: container.mainContext)
        platform.field = FieldSnapshot(text: "Hi. ", selection: NSRange(location: 4, length: 0))
        let undoer = CleanupUndoer(
            platform: platform, ownBundleID: "com.echonode", ownProcessID: FakeInsertionPlatform.echoNodeProcessID
        )
        let offer = CleanupUndoOffer(
            appState: appState, undoer: undoer, history: HistoryStore(context: container.mainContext), shortcut: NoShortcut(),
            present: {}, dismissPill: {}, flash: { _ in }
        )
        learner = CorrectionLearner(
            appState: appState, platform: platform, vocabulary: vocabulary, lexicon: FakeLexicon(names: ["John"]),
            ownBundleID: "com.echonode",
            ownProcessID: FakeInsertionPlatform.echoNodeProcessID,
            isEnabled: { [unowned self] in learningEnabled },
            isDisabled: { [unowned self] bundle, _ in disabledApps.contains(bundle) }
        )
        readback = InsertionReadback(undo: offer, learner: learner)
    }

    func capture(raw: String = "Tell Jon", polished: String = "Tell Jon") -> CapturedDictation {
        CapturedDictation(
            transcript: polished, rawTranscript: raw, duration: 2, shouldPressEnter: false, engine: .parakeet, tokenTimings: nil
        )
    }

    var destination: InsertionDestination {
        InsertionDestination(bundleID: Self.bundleID, url: nil, element: element, ownApp: nil)
    }

    /// The coordinator's sequence: read before, deliver (`duringDelivery` is
    /// whatever the user does while it runs), read after.
    func insert(_ capture: CapturedDictation, duringDelivery: () -> Void = {}) -> PendingCleanupUndo? {
        let target = readback.target(for: capture, to: destination)
        _ = platform.setSelectedText(capture.transcript, on: element)
        duringDelivery()
        return readback.finish(
            capture, delivery: .delivered(via: .accessibility), target: target, to: destination, entry: nil
        )
    }
}

@MainActor
private final class NoShortcut: UndoShortcutArming {
    var onTrigger: (() -> Void)?
    func arm() {}
    func disarm() {}
}

@MainActor
struct InsertionReadbackTests {
    @Test func whenEveryGateHoldsTheFieldIsReadBeforeAndAfterAndLearningStarts() throws {
        let harness = try ReadbackHarness()

        let undo = harness.insert(harness.capture())

        #expect(harness.platform.snapshotRequests.count == 2)
        #expect(harness.learner.isWatching)
        #expect(undo == nil, "cleanup changed nothing")
    }

    @Test func withTheSettingOffAnUnchangedDictationReadsNothing() throws {
        let harness = try ReadbackHarness()
        harness.learningEnabled = false

        _ = harness.insert(harness.capture())

        #expect(harness.platform.snapshotRequests.isEmpty)
        #expect(!harness.learner.isWatching)
    }

    @Test func switchingAppsDuringTranscriptionReadsNothing() throws {
        let harness = try ReadbackHarness()
        harness.platform.frontmostBundleID = "com.other"

        _ = harness.insert(harness.capture())

        #expect(harness.platform.snapshotRequests.isEmpty, "not the background element, before or after")
        #expect(!harness.learner.isWatching)
    }

    @Test func aFieldThatIsNotFocusedIsNeverRead() throws {
        let harness = try ReadbackHarness()
        harness.platform.focusedElementMatches = false

        _ = harness.insert(harness.capture())

        #expect(harness.platform.snapshotRequests.isEmpty)
    }

    @Test func anAppOrSiteWhereDictationIsOffIsNeverRead() throws {
        let harness = try ReadbackHarness()
        harness.disabledApps = [ReadbackHarness.bundleID]

        _ = harness.insert(harness.capture())

        #expect(harness.platform.snapshotRequests.isEmpty)
        #expect(!harness.learner.isWatching)
    }

    @Test func anElementEchoNodeOwnsIsNeverRead() throws {
        let harness = try ReadbackHarness()
        harness.platform.elementProcessID = FakeInsertionPlatform.echoNodeProcessID

        _ = harness.insert(harness.capture())

        #expect(harness.platform.snapshotRequests.isEmpty)
        #expect(!harness.learner.isWatching)
    }

    @Test func aGateThatFailsDuringDeliveryStopsTheReadAfterIt() throws {
        let harness = try ReadbackHarness()

        _ = harness.insert(harness.capture()) { harness.platform.frontmostBundleID = "com.other" }

        #expect(harness.platform.snapshotRequests.count == 1, "only the read before delivery")
        #expect(!harness.learner.isWatching)
    }

    @Test func undoAndLearningShareOneReadAfterTheInsertion() throws {
        let harness = try ReadbackHarness()

        let undo = harness.insert(harness.capture(raw: "um tell jon", polished: "Tell Jon"))

        #expect(harness.platform.snapshotRequests.count == 2)
        #expect(undo?.anchor != nil)
        #expect(harness.learner.isWatching)
    }

    @Test func undoStillWorksWithLearningOff() throws {
        let harness = try ReadbackHarness()
        harness.learningEnabled = false

        let undo = harness.insert(harness.capture(raw: "um tell jon", polished: "Tell Jon"))

        #expect(undo?.anchor != nil)
        #expect(!harness.learner.isWatching)
        #expect(harness.platform.snapshotRequests.count == 2)
    }

    @Test func aDictationFollowedByReturnIsNeverWatched() throws {
        let harness = try ReadbackHarness()
        let submitted = CapturedDictation(
            transcript: "Tell Jon", rawTranscript: "Tell Jon", duration: 2, shouldPressEnter: true, engine: .parakeet,
            tokenTimings: nil
        )

        _ = harness.insert(submitted)

        #expect(harness.platform.snapshotRequests.isEmpty)
        #expect(!harness.learner.isWatching)
    }
}
