@testable import EchoNode
import SwiftData
import Testing

@MainActor
struct AppCategoryStoreTests {
    private func makeContainer() throws -> ModelContainer {
        try ModelContainer(for: AppCategoryAssignment.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    }

    @Test func unassignedBundleIDDefaultsToOther() throws {
        let container = try makeContainer()
        let store = AppCategoryStore(context: container.mainContext)

        #expect(store.category(forBundleID: "com.apple.TextEdit") == .other)
    }

    @Test func nilBundleIDDefaultsToOther() throws {
        let container = try makeContainer()
        let store = AppCategoryStore(context: container.mainContext)

        #expect(store.category(forBundleID: nil) == .other)
    }

    @Test func assignedBundleIDReturnsItsCategory() throws {
        let container = try makeContainer()
        let store = AppCategoryStore(context: container.mainContext)

        store.assign(bundleID: "com.apple.mail", category: .email)

        #expect(store.category(forBundleID: "com.apple.mail") == .email)
    }

    @Test func deleteRemovesAnAssignment() throws {
        let container = try makeContainer()
        let store = AppCategoryStore(context: container.mainContext)
        let assignment = store.assign(bundleID: "com.apple.mail", category: .email)

        store.delete(assignment)

        #expect(store.category(forBundleID: "com.apple.mail") == .other)
    }
}
