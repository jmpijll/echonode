@testable import EchoNode
import SwiftData
import Testing

@MainActor
struct TransformStoreTests {
    private func makeContainer() throws -> ModelContainer {
        try ModelContainer(for: TransformPreset.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    }

    @Test func addInsertsAPreset() throws {
        let container = try makeContainer()
        let store = TransformStore(context: container.mainContext)

        let preset = store.add(name: "Make formal", instruction: "Rewrite in formal English")

        #expect(preset.name == "Make formal")
        #expect(preset.instruction == "Rewrite in formal English")
    }

    @Test func allReflectsAddedPresetsInCreationOrder() throws {
        let container = try makeContainer()
        let store = TransformStore(context: container.mainContext)
        store.add(name: "Make formal", instruction: "Rewrite in formal English")
        store.add(name: "Summarize", instruction: "Summarize in one sentence")

        #expect(store.all().map(\.name) == ["Make formal", "Summarize"])
    }

    @Test func addAssignsIncreasingSortOrder() throws {
        let container = try makeContainer()
        let store = TransformStore(context: container.mainContext)
        let first = store.add(name: "Make formal", instruction: "Rewrite in formal English")
        let second = store.add(name: "Summarize", instruction: "Summarize in one sentence")

        #expect(first.sortOrder == 0)
        #expect(second.sortOrder == 1)
    }

    @Test func deleteRemovesAPresetFromAll() throws {
        let container = try makeContainer()
        let store = TransformStore(context: container.mainContext)
        store.add(name: "Make formal", instruction: "Rewrite in formal English")
        let toDelete = store.add(name: "Summarize", instruction: "Summarize in one sentence")

        store.delete(toDelete)

        #expect(store.all().map(\.name) == ["Make formal"])
    }
}
