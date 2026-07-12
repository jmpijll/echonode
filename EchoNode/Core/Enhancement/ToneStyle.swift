/// A writing tone the AI polish (M6) can target, assigned per `AppCategory`.
nonisolated enum ToneStyle: String, CaseIterable {
    case formal
    case casual
    case veryCasual
    case excited

    var displayName: String {
        switch self {
        case .formal: String(localized: "Formal")
        case .casual: String(localized: "Casual")
        case .veryCasual: String(localized: "Very Casual")
        case .excited: String(localized: "Excited")
        }
    }

    /// Embedded in the model instructions, not shown to the user.
    var promptDescription: String {
        switch self {
        case .formal: "formal and professional"
        case .casual: "casual and conversational"
        case .veryCasual: "very casual, like texting a friend"
        case .excited: "upbeat and enthusiastic"
        }
    }
}
