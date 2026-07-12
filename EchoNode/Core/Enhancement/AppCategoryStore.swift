import SwiftData

/// Thin wrapper around a `ModelContext` for app-category assignments —
/// mirrors `HistoryStore`/`DictionaryStore`.
@MainActor final class AppCategoryStore {
    private let context: ModelContext

    init(context: ModelContext) {
        self.context = context
    }

    @discardableResult
    func assign(bundleID: String, category: AppCategory) -> AppCategoryAssignment {
        let assignment = AppCategoryAssignment(bundleID: bundleID, category: category.rawValue)
        context.insert(assignment)
        save()
        return assignment
    }

    func delete(_ assignment: AppCategoryAssignment) {
        context.delete(assignment)
        save()
    }

    /// The category assigned to `bundleID`, or `.other` if unassigned or unknown.
    func category(forBundleID bundleID: String?) -> AppCategory {
        guard let bundleID else { return .other }
        let assignments = (try? context.fetch(FetchDescriptor<AppCategoryAssignment>())) ?? []
        guard let match = assignments.first(where: { $0.bundleID == bundleID }) else { return .other }
        return AppCategory(rawValue: match.category) ?? .other
    }

    private func save() {
        do {
            try context.save()
        } catch {
            Log.app.error("Failed to save app category assignment: \(error.localizedDescription, privacy: .public)")
        }
    }
}
