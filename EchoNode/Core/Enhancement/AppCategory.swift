/// A bucket the frontmost app is assigned to, so AI polish (M6) can apply a
/// different tone per category. `.other` is the default for unassigned apps.
nonisolated enum AppCategory: String, CaseIterable {
    case personal
    case work
    case email
    case other

    var displayName: String {
        switch self {
        case .personal: "Personal"
        case .work: "Work"
        case .email: "Email"
        case .other: "Other"
        }
    }
}
