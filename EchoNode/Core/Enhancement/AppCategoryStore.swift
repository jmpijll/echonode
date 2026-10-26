import SwiftData

/// Thin wrapper around a `ModelContext` for app-category assignments —
/// mirrors `HistoryStore`/`DictionaryStore`.
@MainActor final class AppCategoryStore {
    private let context: ModelContext

    init(context: ModelContext) {
        self.context = context
    }

    /// Assigns `category` to `bundleID`, updating an existing assignment in
    /// place. `.other` is what an unassigned app resolves to, so setting it
    /// removes the assignment rather than storing a redundant row.
    func set(bundleID: String, category: AppCategory) {
        let existing = assignments().first { $0.bundleID == bundleID }
        switch (existing, category) {
        case let (existing?, .other):
            context.delete(existing)
        case let (existing?, _):
            existing.category = category.rawValue
        case (nil, .other):
            return
        case (nil, _):
            context.insert(AppCategoryAssignment(bundleID: bundleID, category: category.rawValue))
        }
        save()
    }

    /// The category assigned to `bundleID`, or `.other` if unassigned or unknown.
    func category(forBundleID bundleID: String?) -> AppCategory {
        guard let bundleID else { return .other }
        guard let match = assignments().first(where: { $0.bundleID == bundleID }) else { return .other }
        return AppCategory(rawValue: match.category) ?? .other
    }

    private func assignments() -> [AppCategoryAssignment] {
        (try? context.fetch(FetchDescriptor<AppCategoryAssignment>())) ?? []
    }

    private func save() {
        do {
            try context.save()
        } catch {
            Log.app.error("Failed to save app category assignment: \(error.localizedDescription, privacy: .public)")
        }
    }
}
