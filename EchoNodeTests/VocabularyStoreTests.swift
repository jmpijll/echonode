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

    // MARK: - Learned words

    @Test func learnAddsAMarkedTermWithoutAliases() throws {
        let container = try makeContainer()
        let store = VocabularyStore(context: container.mainContext)

        #expect(store.learn("Sjoerd"))

        let term = try #require(store.all().first)
        #expect(term.text == "Sjoerd")
        #expect(term.isLearned)
        #expect(term.aliases.isEmpty)
        #expect(!store.add(text: "Typed").isLearned)
    }

    @Test func learnSkipsWhatIsAlreadySavedInAnyCaseOrAccent() throws {
        let container = try makeContainer()
        let store = VocabularyStore(context: container.mainContext)
        store.add(text: "Jürgen", aliasesText: "Yurgen")

        #expect(!store.learn("jurgen"))
        #expect(!store.learn("YURGEN"))
        #expect(!store.learn("  "))
        #expect(store.learn("Sjoerd"))
        #expect(!store.learn("sjoerd"))
        #expect(store.all().count == 2)
    }

    @Test func learnStopsAtTheCap() throws {
        let container = try makeContainer()
        let store = VocabularyStore(context: container.mainContext)
        for index in 0 ..< VocabularyStore.maxLearnedTerms {
            #expect(store.learn("Term\(String(repeating: "x", count: index))"))
        }

        #expect(!store.learn("OneTooMany"))
        store.add(text: "StillAllowedByHand")
        #expect(store.all().count == VocabularyStore.maxLearnedTerms + 1)
    }

    @Test func removeAllLearnedKeepsTheTermsTheUserTyped() throws {
        let container = try makeContainer()
        let store = VocabularyStore(context: container.mainContext)
        store.add(text: "NVIDIA")
        store.learn("Sjoerd")
        store.learn("Marie")

        store.removeAllLearned()

        #expect(store.all().map(\.text) == ["NVIDIA"])
    }
}
