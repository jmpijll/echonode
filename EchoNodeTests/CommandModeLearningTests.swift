@testable import EchoNode
import SwiftData
import Testing

@MainActor
struct CommandModeLearningTests {
    /// The container must outlive the store — its context traps once the container is gone.
    private func makeStore() throws -> (store: DictionaryStore, container: ModelContainer) {
        let container = try ModelContainer(for: DictionaryEntry.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        return (DictionaryStore(context: container.mainContext), container)
    }

    private func result(_ text: String) -> CommandResult {
        CommandResult(instruction: "jamie", text: text, engine: .parakeet)
    }

    @Test func learnsALikelyCorrectionAfterASuccessfulInsertion() throws {
        let (store, container) = try makeStore()
        defer { withExtendedLifetime(container) {} }

        let learned = CommandModeCoordinator.learnCorrection(from: result("Jamie"), replacing: "jimmy", inserted: true, into: store)

        #expect(learned)
        #expect(store.allReplacements().map(\.replacement) == ["Jamie"])
    }

    @Test func learnsNothingWhenInsertionFailed() throws {
        let (store, container) = try makeStore()
        defer { withExtendedLifetime(container) {} }

        let learned = CommandModeCoordinator.learnCorrection(from: result("Jamie"), replacing: "jimmy", inserted: false, into: store)

        #expect(!learned)
        #expect(store.allReplacements().isEmpty)
    }

    @Test func learnsNothingWithoutASelection() throws {
        let (store, container) = try makeStore()
        defer { withExtendedLifetime(container) {} }

        let learned = CommandModeCoordinator.learnCorrection(from: result("Jamie"), replacing: nil, inserted: true, into: store)

        #expect(!learned)
        #expect(store.allReplacements().isEmpty)
    }

    @Test func learnsNothingFromAGeneralRewrite() throws {
        let (store, container) = try makeStore()
        defer { withExtendedLifetime(container) {} }
        let longRewrite = result("Dear colleague, I would like to formally request an update on the status of the report.")

        let learned = CommandModeCoordinator.learnCorrection(
            from: longRewrite, replacing: "hey send me the report", inserted: true, into: store
        )

        #expect(!learned)
        #expect(store.allReplacements().isEmpty)
    }
}
