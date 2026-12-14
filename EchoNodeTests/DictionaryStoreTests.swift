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
        #expect(!entry.isLearned)
    }

    @Test func learnInsertsANewLearnedEntry() throws {
        let container = try makeContainer()
        let store = DictionaryStore(context: container.mainContext)

        let entry = try #require(store.learn(phrase: "jimmy", correction: "Jamie"))

        #expect(entry.phrase == "jimmy")
        #expect(entry.correction == "Jamie")
        #expect(entry.isLearned)
    }

    @Test func learnTrimsSurroundingWhitespaceBeforeStoring() throws {
        let container = try makeContainer()
        let store = DictionaryStore(context: container.mainContext)

        let entry = try #require(store.learn(phrase: " jimmy\n", correction: "\tJamie "))

        #expect(entry.phrase == "jimmy")
        #expect(entry.correction == "Jamie")
        let replacements = store.allReplacements()
        #expect(replacements.count == 1)
        #expect(replacements.first?.phrase == "jimmy")
        #expect(replacements.first?.replacement == "Jamie")
    }

    @Test func learnIgnoresBlankPhrasesOrCorrections() throws {
        let container = try makeContainer()
        let store = DictionaryStore(context: container.mainContext)

        #expect(store.learn(phrase: "   ", correction: "Jamie") == nil)
        #expect(store.learn(phrase: "jimmy", correction: "\n") == nil)
        #expect(store.allReplacements().isEmpty)
    }

    @Test func learnUpdatesAnExistingCaseInsensitiveMatchInsteadOfDuplicating() throws {
        let container = try makeContainer()
        let store = DictionaryStore(context: container.mainContext)
        store.add(phrase: "Jimmy", correction: "Jimbo")

        store.learn(phrase: "jimmy", correction: "Jamie")

        let replacements = store.allReplacements()
        #expect(replacements.count == 1)
        #expect(replacements.first?.replacement == "Jamie")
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
