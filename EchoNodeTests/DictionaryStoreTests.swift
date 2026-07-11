@testable import EchoNode
import SwiftData
import Testing

@MainActor
struct DictionaryStoreTests {
    private func makeContainer() throws -> ModelContainer {
        try ModelContainer(for: DictionaryEntry.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    }

    @Test func addInsertsAnEntry() throws {
        let container = try makeContainer()
        let store = DictionaryStore(context: container.mainContext)

        let entry = store.add(phrase: "jimmy", correction: "Jamie")

        #expect(entry.phrase == "jimmy")
        #expect(entry.correction == "Jamie")
    }

    @Test func allReplacementsReflectsAddedEntries() throws {
        let container = try makeContainer()
        let store = DictionaryStore(context: container.mainContext)
        store.add(phrase: "jimmy", correction: "Jamie")
        store.add(phrase: "git hub", correction: "GitHub")

        let replacements = store.allReplacements()
        #expect(Set(replacements.map(\.phrase)) == ["jimmy", "git hub"])
    }

    @Test func deleteRemovesOnlyThatEntry() throws {
        let container = try makeContainer()
        let store = DictionaryStore(context: container.mainContext)
        let keep = store.add(phrase: "keep", correction: "Keep")
        let remove = store.add(phrase: "remove", correction: "Remove")

        store.delete(remove)

        #expect(store.allReplacements().map(\.phrase) == [keep.phrase])
    }
}
