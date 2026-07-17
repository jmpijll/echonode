@testable import EchoNode
import SwiftData
import Testing

@MainActor
struct VocabularyStoreTests {
    private func makeContainer() throws -> ModelContainer {
        try ModelContainer(for: VocabularyTerm.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    }

    @Test func addInsertsATerm() throws {
        let container = try makeContainer()
        let store = VocabularyStore(context: container.mainContext)

        let term = store.add(text: "NVIDIA", aliasesText: "in video, envidia")

        #expect(term.text == "NVIDIA")
        #expect(term.aliasesText == "in video, envidia")
    }

    @Test func allReflectsAddedTermsInCreationOrder() throws {
        let container = try makeContainer()
        let store = VocabularyStore(context: container.mainContext)
        store.add(text: "NVIDIA")
        store.add(text: "PyTorch")

        #expect(store.all().map(\.text) == ["NVIDIA", "PyTorch"])
    }

    @Test func allTermsConvertsToThePlainSendableSnapshot() throws {
        let container = try makeContainer()
        let store = VocabularyStore(context: container.mainContext)
        store.add(text: "NVIDIA", aliasesText: "in video, envidia")

        let terms = store.allTerms()
        #expect(terms.count == 1)
        #expect(terms.first?.text == "NVIDIA")
        #expect(terms.first?.aliases == ["in video", "envidia"])
    }

    @Test func deleteRemovesOnlyThatTerm() throws {
        let container = try makeContainer()
        let store = VocabularyStore(context: container.mainContext)
        let keep = store.add(text: "keep")
        let remove = store.add(text: "remove")

        store.delete(remove)

        #expect(store.all().map(\.text) == [keep.text])
    }

    // MARK: - VocabularyTerm.aliases parsing

    @Test func aliasesTrimsWhitespaceAroundEachEntry() {
        let term = VocabularyTerm(text: "NVIDIA", aliasesText: " in video , envidia ", sortOrder: 0)
        #expect(term.aliases == ["in video", "envidia"])
    }

    @Test func aliasesDropsEmptyEntriesFromTrailingOrDoubleCommas() {
        let term = VocabularyTerm(text: "NVIDIA", aliasesText: "in video,, envidia,", sortOrder: 0)
        #expect(term.aliases == ["in video", "envidia"])
    }

    @Test func emptyAliasesTextYieldsNoAliases() {
        let term = VocabularyTerm(text: "NVIDIA", sortOrder: 0)
        #expect(term.aliases.isEmpty)
    }
}
