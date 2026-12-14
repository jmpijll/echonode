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

    /// Rows learned before trimming existed can still hold the double-click
    /// selection's trailing space. Reading them trimmed keeps `PhraseReplacer`
    /// from eating the following space ("I saw Jamietoday").
    @Test func aLegacyLearnedRowWithATrailingSpaceStillReplacesCleanly() throws {
        let container = try makeContainer()
        let context = container.mainContext
        context.insert(DictionaryEntry(phrase: "jimmy ", correction: "Jamie", isLearned: true))
        try context.save()
        let store = DictionaryStore(context: context)

        let replacements = store.allReplacements()
        #expect(replacements.map(\.phrase) == ["jimmy"])

        let result = EnhancementPipeline.process(
            "I saw jimmy today", dictionary: replacements, snippets: [], language: .english
        )
        #expect(result.text == "I saw Jamie today.")
    }

    @Test func learnReusesAndRepairsALegacyLearnedRowWithATrailingSpace() throws {
        let container = try makeContainer()
        let context = container.mainContext
        context.insert(DictionaryEntry(phrase: "jimmy ", correction: "Jamie", isLearned: true))
        try context.save()
        let store = DictionaryStore(context: context)

        let entry = try #require(store.learn(phrase: "jimmy", correction: "Jimmy"))

        #expect(entry.phrase == "jimmy")
        #expect(entry.correction == "Jimmy")
        #expect(store.allReplacements().count == 1)
    }

    @Test func aLearnedRowThatTrimsToNothingIsNotAReplacement() throws {
        let container = try makeContainer()
        let context = container.mainContext
        context.insert(DictionaryEntry(phrase: "   ", correction: "Jamie", isLearned: true))
        try context.save()

        #expect(DictionaryStore(context: context).allReplacements().isEmpty)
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
