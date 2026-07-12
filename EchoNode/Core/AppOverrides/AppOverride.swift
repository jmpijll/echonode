import SwiftData

/// Per-app (by bundle identifier) overrides of otherwise-global settings
/// (M8) — distinct from `AppCategoryAssignment` (M6), which only assigns a
/// tone category. Every override field is optional/off by default so an
/// `AppOverride` only needs to exist once a user actually overrides
/// something for that app.
@Model
final class AppOverride {
    var bundleID: String
    /// When `true`, dictation and Command Mode hotkeys do nothing while
    /// this app is frontmost.
    var isDisabled: Bool = false
    /// `CleanupIntensity.rawValue`; `nil` means "use the global setting".
    var cleanupIntensity: String?
    /// `TranscriptionEngineKind.rawValue`; `nil` means "use the global setting".
    var transcriptionEngine: String?
    /// Whether `languageISOCode` should be used at all — needed because a
    /// `nil` ISO code is itself meaningful (explicit Auto-detect override),
    /// so it can't double as "no override".
    var hasLanguageOverride: Bool = false
    /// ISO 639-1 code; `nil` (with `hasLanguageOverride == true`) means an
    /// explicit Auto-detect override for this app.
    var languageISOCode: String?

    init(bundleID: String) {
        self.bundleID = bundleID
    }
}
