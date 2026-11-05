/// How extensively Foundation Models edits the deterministic output. The
/// selected tone decides whether those edits may include rewording. `.off` skips AI polish entirely — the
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
        case .light: String(localized: "Small corrections. With a tone selected, allows minor wording changes.")
        case .standard: String(localized: "Fixes grammar and flow. Rewords only with a tone selected.")
        case .aggressive: String(localized: "Thorough cleanup. Rewords for clarity only with a tone selected.")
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
