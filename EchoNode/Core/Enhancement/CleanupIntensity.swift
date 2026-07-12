/// How aggressively the Foundation Models AI polish (M6) rewrites the
/// deterministic pipeline's output. `.off` skips AI polish entirely — the
/// rule pipeline's output is used as-is, same as when Apple Intelligence
/// itself is unavailable.
nonisolated enum CleanupIntensity: String, CaseIterable {
    case off
    case light
    case standard
    case aggressive

    var displayName: String {
        switch self {
        case .off: String(localized: "Off")
        case .light: String(localized: "Light")
        case .standard: String(localized: "Standard")
        case .aggressive: String(localized: "Aggressive")
        }
    }

    var explanation: String {
        switch self {
        case .off: String(localized: "No AI rewriting — just the basics, like removing filler words.")
        case .light: String(localized: "Minor wording tweaks; stays very close to what you said.")
        case .standard: String(localized: "Natural phrasing and flow while preserving your meaning.")
        case .aggressive: String(localized: "More thorough rewriting for clarity and tone.")
        }
    }

    /// Embedded in the model instructions, not shown to the user.
    var promptDescription: String {
        switch self {
        case .off: "no"
        case .light: "minimal, conservative"
        case .standard: "natural, moderate"
        case .aggressive: "thorough"
        }
    }
}
