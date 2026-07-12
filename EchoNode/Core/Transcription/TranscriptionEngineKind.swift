/// The selectable ASR backends (ADR 0002).
nonisolated enum TranscriptionEngineKind: String, CaseIterable {
    case parakeet
    case whisper

    /// Plain-language name shown to users — deliberately no model naming,
    /// which means nothing to most people. `technicalName` carries that for
    /// anyone curious enough to look.
    var displayName: String {
        switch self {
        case .parakeet: String(localized: "Fast (Recommended)")
        case .whisper: String(localized: "Multilingual")
        }
    }

    /// One-line summary of what actually differs — shown as secondary text
    /// next to `displayName`, not instead of it.
    var summary: String {
        switch self {
        case .parakeet: String(localized: "Quicker, and covers 25 languages including Dutch.")
        case .whisper: String(localized: "A little slower, but understands 99+ languages.")
        }
    }

    /// The underlying model — shown only as small print for anyone curious,
    /// never as the primary label.
    var technicalName: String {
        switch self {
        case .parakeet: "Parakeet TDT v3"
        case .whisper: "Whisper large-v3-turbo"
        }
    }
}
