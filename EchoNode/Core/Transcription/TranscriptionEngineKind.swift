/// The selectable ASR backends (ADR 0002).
nonisolated enum TranscriptionEngineKind: String, CaseIterable, Sendable {
    case parakeet
    case whisper

    var displayName: String {
        switch self {
        case .parakeet: "Parakeet v3 (default)"
        case .whisper: "Whisper large-v3-turbo (multilingual)"
        }
    }
}
