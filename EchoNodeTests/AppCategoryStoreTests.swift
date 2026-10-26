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

    @Test func settingACategoryAssignsIt() throws {
        let container = try makeContainer()
        let store = AppCategoryStore(context: container.mainContext)

        store.set(bundleID: "com.apple.mail", category: .email)

        #expect(store.category(forBundleID: "com.apple.mail") == .email)
    }

    @Test func settingAgainChangesTheCategoryWithoutDuplicating() throws {
        let container = try makeContainer()
        let store = AppCategoryStore(context: container.mainContext)
        store.set(bundleID: "com.apple.mail", category: .email)

        store.set(bundleID: "com.apple.mail", category: .code)

        #expect(store.category(forBundleID: "com.apple.mail") == .code)
        #expect(try container.mainContext.fetch(FetchDescriptor<AppCategoryAssignment>()).count == 1)
    }

    @Test func settingOtherRemovesTheAssignment() throws {
        let container = try makeContainer()
        let store = AppCategoryStore(context: container.mainContext)
        store.set(bundleID: "com.apple.mail", category: .email)

        store.set(bundleID: "com.apple.mail", category: .other)

        #expect(store.category(forBundleID: "com.apple.mail") == .other)
        #expect(try container.mainContext.fetch(FetchDescriptor<AppCategoryAssignment>()).isEmpty)
    }

    @Test func settingOtherOnAnUnassignedAppStoresNothing() throws {
        let container = try makeContainer()
        let store = AppCategoryStore(context: container.mainContext)

        store.set(bundleID: "com.apple.mail", category: .other)

        #expect(try container.mainContext.fetch(FetchDescriptor<AppCategoryAssignment>()).isEmpty)
    }
}
