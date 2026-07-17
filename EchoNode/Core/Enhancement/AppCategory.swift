/// A bucket the frontmost app is assigned to, so AI polish (M6) can apply a
/// different tone per category. `.other` is the default for unassigned apps.
nonisolated enum AppCategory: String, CaseIterable {
    case personal
    case work
    case email
    case code
    case other

    var displayName: String {
        switch self {
        case .personal: String(localized: "Personal")
        case .work: String(localized: "Work")
        case .email: String(localized: "Email")
        case .code: String(localized: "Code")
        case .other: String(localized: "Other")
        }
    }
}
