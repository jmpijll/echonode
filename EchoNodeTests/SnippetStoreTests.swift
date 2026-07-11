@testable import EchoNode
import SwiftData
import Testing

@MainActor
struct SnippetStoreTests {
    private func makeContainer() throws -> ModelContainer {
        try ModelContainer(for: VoiceSnippet.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    }

    @Test func addInsertsASnippet() throws {
        let container = try makeContainer()
        let store = SnippetStore(context: container.mainContext)

        let snippet = store.add(trigger: "my email", expansion: "jamie@example.com")

        #expect(snippet.trigger == "my email")
        #expect(snippet.expansion == "jamie@example.com")
    }

    @Test func allReplacementsReflectsAddedSnippets() throws {
        let container = try makeContainer()
        let store = SnippetStore(context: container.mainContext)
        store.add(trigger: "my email", expansion: "jamie@example.com")
        store.add(trigger: "my address", expansion: "123 Main St")

        let replacements = store.allReplacements()
        #expect(Set(replacements.map(\.phrase)) == ["my email", "my address"])
    }

    @Test func deleteRemovesOnlyThatSnippet() throws {
        let container = try makeContainer()
        let store = SnippetStore(context: container.mainContext)
        let keep = store.add(trigger: "keep", expansion: "Keep")
        let remove = store.add(trigger: "remove", expansion: "Remove")

        store.delete(remove)

        #expect(store.allReplacements().map(\.phrase) == [keep.trigger])
    }
}
