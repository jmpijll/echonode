import ApplicationServices
@testable import EchoNode
import Foundation
import SwiftData
import Testing

/// What `CorrectionLearner` is allowed to read, and when, then what it learns.
/// All through `FakeInsertionPlatform`, so no Accessibility permission is needed.
@MainActor
private final class LearnerHarness {
    static let bundleID = "com.app"
    let platform = FakeInsertionPlatform(frontmostBundleID: bundleID)
    let clock = ManualClock()
    let container: ModelContainer
    let vocabulary: VocabularyStore
    let appState = AppState()
    var enabled = true
    var disabledApps: Set<String> = []
    private(set) var learner: CorrectionLearner!
    private(set) var anchor: InsertionAnchor!
    let element = AXUIElementCreateSystemWide()

    init(
        inserted: String = "Tell jon about the meeting", lexicon: FakeLexicon = FakeLexicon(names: ["John", "Sjoerd", "Marie"])
    ) throws {
        container = try ModelContainer(for: VocabularyTerm.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        vocabulary = VocabularyStore(context: container.mainContext)
        platform.field = FieldSnapshot(text: "", selection: NSRange(location: 0, length: 0))
        let undoer = CleanupUndoer(platform: platform, ownBundleID: "com.echonode", ownProcessID: FakeInsertionPlatform.echoNodeProcessID)
        let before = undoer.snapshot(of: element)
        _ = platform.setSelectedText(inserted, on: element)
        anchor = undoer.anchor(afterInserting: inserted, element: element, bundleID: Self.bundleID, before: before)
        platform.resetReadLog()
        learner = CorrectionLearner(
            platform: platform, vocabulary: vocabulary, lexicon: lexicon, ownBundleID: "com.echonode",
            ownProcessID: FakeInsertionPlatform.echoNodeProcessID, clock: clock,
            isEnabled: { [unowned self] in enabled },
            isDisabled: { [unowned self] bundle, _ in disabledApps.contains(bundle) },
            isIdle: { [unowned self] in appState.phase == .idle }
        )
    }

    func begin() {
        learner.begin(watching: anchor, url: nil)
    }

    /// Lets the learner's loop reach its next sleep, then moves time on one poll.
    func tick() async {
        for _ in 0 ..< 200 where !clock.hasSleepers {
            await Task.yield()
        }
        clock.advance(by: CorrectionLearner.pollInterval)
        for _ in 0 ..< 20 {
            await Task.yield()
        }
    }

    func ticks(_ count: Int) async {
        for _ in 0 ..< count {
            await tick()
        }
    }

    func userEdits(to text: String) {
        platform.field = FieldSnapshot(text: text, selection: NSRange(location: text.utf16.count, length: 0))
    }

    var learnedWords: [String] {
        vocabulary.all().filter(\.isLearned).map(\.text)
    }
}

@MainActor
struct CorrectionLearnerTests {
    // MARK: - Learning

    @Test func learnsANameOnceTheEditHasSettled() async throws {
        let harness = try LearnerHarness()
        harness.begin()

        harness.userEdits(to: "Tell John about the meeting")
        await harness.tick() // first sighting of the edit
        #expect(harness.learnedWords.isEmpty, "a half-finished edit is not learned from")
        await harness.tick() // unchanged since the last look

        #expect(harness.learnedWords == ["John"])
    }

    @Test func doesNotLearnFromAnEditThatKeepsChanging() async throws {
        let harness = try LearnerHarness()
        harness.begin()

        harness.userEdits(to: "Tell Jo about the meeting")
        await harness.tick()
        harness.userEdits(to: "Tell Joh about the meeting")
        await harness.tick()
        harness.userEdits(to: "Tell John about the meeting")
        await harness.tick()

        #expect(harness.learnedWords.isEmpty)
        await harness.tick()
        #expect(harness.learnedWords == ["John"])
    }

    @Test func learnsNothingWhenTheTextIsUnchanged() async throws {
        let harness = try LearnerHarness()
        harness.begin()

        await harness.ticks(6)

        #expect(harness.learnedWords.isEmpty)
    }

    @Test func neverLearnsACommonWord() async throws {
        let harness = try LearnerHarness(inserted: "Tell mundy about the meeting", lexicon: FakeLexicon(knownWords: ["monday"], names: []))
        harness.begin()

        harness.userEdits(to: "Tell Monday about the meeting")
        await harness.ticks(3)

        #expect(harness.learnedWords.isEmpty)
    }

    @Test func aWordAlreadyInTheVocabularyIsNotAddedAgain() async throws {
        let harness = try LearnerHarness()
        harness.vocabulary.add(text: "john")
        harness.begin()

        harness.userEdits(to: "Tell John about the meeting")
        await harness.ticks(3)

        #expect(harness.vocabulary.all().map(\.text) == ["john"])
    }

    @Test func createsNoReplacementRuleOrAlias() async throws {
        let harness = try LearnerHarness()
        harness.begin()

        harness.userEdits(to: "Tell John about the meeting")
        await harness.ticks(3)

        let term = try #require(harness.vocabulary.all().first)
        #expect(term.aliases.isEmpty)
        #expect(term.isLearned)
    }

    @Test func learnsAgainAfterALaterCorrection() async throws {
        let harness = try LearnerHarness(inserted: "Tell jon and marie about it")
        harness.begin()

        harness.userEdits(to: "Tell John and marie about it")
        await harness.ticks(3)
        harness.userEdits(to: "Tell John and Marie about it")
        await harness.ticks(3)

        #expect(harness.learnedWords == ["John", "Marie"])
    }

    @Test func anUndoEndsTheSession() async throws {
        let harness = try LearnerHarness()
        harness.begin()
        #expect(harness.learner.isWatching)

        harness.learner.stop()
        harness.userEdits(to: "Tell John about the meeting")
        await harness.ticks(3)

        #expect(!harness.learner.isWatching)
        #expect(harness.learnedWords.isEmpty)
        #expect(harness.platform.snapshotRequests.isEmpty)
    }

    // MARK: - What it may read

    @Test func readsNothingWhileTheSettingIsOff() async throws {
        let harness = try LearnerHarness()
        harness.enabled = false

        harness.begin()
        await harness.ticks(3)

        #expect(!harness.learner.isWatching)
        #expect(harness.platform.snapshotRequests.isEmpty)
    }

    @Test func turningTheSettingOffMidSessionStopsReading() async throws {
        let harness = try LearnerHarness()
        harness.begin()
        await harness.tick()
        let readsSoFar = harness.platform.snapshotRequests.count
        #expect(readsSoFar == 1)

        harness.enabled = false
        harness.userEdits(to: "Tell John about the meeting")
        await harness.ticks(4)

        #expect(harness.platform.snapshotRequests.count == readsSoFar)
        #expect(harness.learnedWords.isEmpty)
        #expect(!harness.learner.isWatching)
    }

    @Test func readsOnlyTheElementItInsertedInto() async throws {
        let harness = try LearnerHarness()
        harness.begin()

        await harness.ticks(5)

        #expect(!harness.platform.snapshotRequests.isEmpty)
        #expect(harness.platform.snapshotRequests.allSatisfy { CFEqual($0, harness.element) })
    }

    @Test func stopsReadingAfterAboutAMinute() async throws {
        let harness = try LearnerHarness()
        harness.begin()

        await harness.ticks(30)

        let reads = harness.platform.snapshotRequests.count
        #expect(reads == 20, "one look every 3 s for 60 s")
        #expect(!harness.learner.isWatching)
        harness.userEdits(to: "Tell John about the meeting")
        await harness.ticks(4)
        #expect(harness.platform.snapshotRequests.count == reads)
        #expect(harness.learnedWords.isEmpty)
    }

    @Test func doesNotReadWhileAnotherAppIsInFront() async throws {
        let harness = try LearnerHarness()
        harness.platform.frontmostBundleID = "com.other"
        harness.begin()

        await harness.ticks(4)

        #expect(harness.platform.snapshotRequests.isEmpty)
        harness.platform.frontmostBundleID = LearnerHarness.bundleID
        await harness.tick()
        #expect(harness.platform.snapshotRequests.count == 1, "it resumes when the user comes back")
    }

    @Test func doesNotReadWhileEchoNodeIsInFront() async throws {
        let harness = try LearnerHarness()
        harness.platform.frontmostBundleID = "com.echonode"
        harness.begin()

        await harness.ticks(3)

        #expect(harness.platform.snapshotRequests.isEmpty)
    }

    @Test func doesNotReadWhileTheFieldIsNotFocused() async throws {
        let harness = try LearnerHarness()
        harness.platform.focusedElementMatches = false
        harness.begin()

        await harness.ticks(4)

        #expect(harness.platform.snapshotRequests.isEmpty)
    }

    @Test func doesNotReadWhileEchoNodeIsBusy() async throws {
        let harness = try LearnerHarness()
        harness.appState.transition(to: .recording)
        harness.begin()

        await harness.ticks(3)

        #expect(harness.platform.snapshotRequests.isEmpty)
    }

    @Test func neverReadsInAnAppWhereDictationIsOff() async throws {
        let harness = try LearnerHarness()
        harness.disabledApps = [LearnerHarness.bundleID]

        harness.begin()
        await harness.ticks(3)

        #expect(!harness.learner.isWatching)
        #expect(harness.platform.snapshotRequests.isEmpty)
    }

    @Test func turningDictationOffForTheAppMidSessionEndsIt() async throws {
        let harness = try LearnerHarness()
        harness.begin()
        await harness.tick()
        let reads = harness.platform.snapshotRequests.count

        harness.disabledApps = [LearnerHarness.bundleID]
        await harness.ticks(3)

        #expect(harness.platform.snapshotRequests.count == reads)
        #expect(!harness.learner.isWatching)
    }

    @Test func anUnreadableFieldEndsTheSession() async throws {
        let harness = try LearnerHarness()
        harness.begin()
        harness.platform.field = nil // what a secure field or a closed document reads as

        await harness.ticks(3)

        #expect(!harness.learner.isWatching)
        #expect(harness.platform.snapshotRequests.count == 1)
    }

    @Test func aNewDictationReplacesTheOldSession() async throws {
        let harness = try LearnerHarness()
        harness.begin()
        harness.begin()
        await harness.ticks(2)

        #expect(harness.learner.isWatching)
        #expect(harness.platform.snapshotRequests.count == 2, "one session reading, not two")
    }

    @Test func keepsNothingButTheAcceptedWords() async throws {
        let harness = try LearnerHarness()
        harness.begin()
        harness.userEdits(to: "Tell John about the secret meeting at 5")

        await harness.ticks(4)

        #expect(harness.vocabulary.all().map(\.text) == ["John"])
        #expect(harness.learner.isWatching)
        harness.learner.stop()
        #expect(!harness.learner.isWatching)
    }
}

@MainActor
struct CorrectionLearnerOwnershipTests {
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
