import SwiftData

/// Assigns a frontmost app (by bundle identifier) to an `AppCategory`, so
/// AI polish (M6) can apply that category's tone automatically.
@Model
final class AppCategoryAssignment {
    var bundleID: String
    /// `AppCategory.rawValue`.
    var category: String

    init(bundleID: String, category: String) {
        self.bundleID = bundleID
        self.category = category
    }
}
