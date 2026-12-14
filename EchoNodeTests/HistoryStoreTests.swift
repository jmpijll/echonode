@testable import EchoNode
import SwiftData
import Testing

@MainActor
struct HistoryStoreTests {
    /// An in-memory container so tests never touch disk or need TCC grants.
    private func makeContainer() throws -> ModelContainer {
        try ModelContainer(for: DictationHistoryEntry.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    }

    @Test func latestTextIsTheMostRecentEntryOrNilForAnEmptyHistory() throws {
        let container = try makeContainer()
        let store = HistoryStore(context: container.mainContext)
        #expect(store.latestText() == nil)

        store.record(text: "first", rawText: "first", targetAppBundleID: nil, duration: 1, engine: "parakeet")
        store.record(text: "second", rawText: "second", targetAppBundleID: nil, duration: 1, engine: "parakeet")

        #expect(store.latestText() == "second")
    }

    @Test func recordInsertsAnEntryWithTheGivenFields() throws {
        let container = try makeContainer()
        let store = HistoryStore(context: container.mainContext)

        let entry = store.record(
            text: "hello world", rawText: "um hello world", targetAppBundleID: "com.apple.TextEdit", duration: 1.5, engine: "parakeet"
        )

        #expect(entry.text == "hello world")
        #expect(entry.rawText == "um hello world")
        #expect(entry.targetAppBundleID == "com.apple.TextEdit")
        #expect(entry.duration == 1.5)
        #expect(entry.engine == "parakeet")
    }

    @Test func recordedEntriesAreFetchable() throws {
        let container = try makeContainer()
        let store = HistoryStore(context: container.mainContext)
        store.record(text: "first", rawText: "first", targetAppBundleID: nil, duration: 1, engine: "parakeet")
        store.record(text: "second", rawText: "second", targetAppBundleID: nil, duration: 1, engine: "whisper")

        let fetched = try container.mainContext.fetch(FetchDescriptor<DictationHistoryEntry>())
        #expect(fetched.count == 2)
        #expect(Set(fetched.map(\.text)) == ["first", "second"])
    }

    @Test func markingCleanupUndoneKeepsTheRawTextAsTheEntryText() throws {
        let container = try makeContainer()
        let store = HistoryStore(context: container.mainContext)
        let entry = store.record(text: "Hello.", rawText: "um hello", targetAppBundleID: nil, duration: 1, engine: "parakeet")
        #expect(!entry.cleanupUndone)

        store.markCleanupUndone(entry)

        #expect(entry.cleanupUndone)
        #expect(store.textEdits == 1)
        #expect(entry.text == "um hello")
        #expect(entry.rawText == "um hello")
    }

    @Test func deleteRemovesOnlyThatEntry() throws {
        let container = try makeContainer()
        let store = HistoryStore(context: container.mainContext)
        let keep = store.record(text: "keep", rawText: "keep", targetAppBundleID: nil, duration: 1, engine: "parakeet")
        let remove = store.record(text: "remove", rawText: "remove", targetAppBundleID: nil, duration: 1, engine: "parakeet")

        store.delete(remove)

        let remaining = try container.mainContext.fetch(FetchDescriptor<DictationHistoryEntry>())
        #expect(remaining.map(\.text) == [keep.text])
    }

    @Test func deleteAllClearsEverything() async throws {
        let container = try makeContainer()
        let store = HistoryStore(context: container.mainContext)
        store.record(text: "one", rawText: "one", targetAppBundleID: nil, duration: 1, engine: "parakeet")
        store.record(text: "two", rawText: "two", targetAppBundleID: nil, duration: 1, engine: "parakeet")

        await store.deleteAll()

        let remaining = try container.mainContext.fetch(FetchDescriptor<DictationHistoryEntry>())
        #expect(remaining.isEmpty)
    }
}
