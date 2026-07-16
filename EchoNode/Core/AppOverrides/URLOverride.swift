import SwiftData

/// A site-level override (M19) nested under a browser's `AppOverride` —
/// e.g. "always disable dictation on my banking site" or "use a formal tone
/// on the company wiki, even though this browser is otherwise casual."
/// Every field is optional/off, meaning "inherit whatever the parent
/// `AppOverride` (or the global default, if the app has no override either)
/// already resolves to" — mirroring `AppOverride`'s own optional-field
/// pattern one layer down, not a fresh design.
@Model
final class URLOverride {
    /// Matched against the current tab's URL host as an exact match or a
    /// domain suffix (`mail.google.com` matches `mail.google.com` and any
    /// subdomain of it, but not `google.com` alone) — see
    /// `AppOverrideStore.matchingURLOverride`.
    var urlPattern: String
    /// `nil` means "inherit the parent `AppOverride`'s `isDisabled`" — unlike
    /// `AppOverride.isDisabled` (a bare `Bool`, fine there because it only
    /// ever falls back to one level), this needs a real tri-state since
    /// there are now two levels below "the global default" to fall through.
    var isDisabled: Bool?
    /// `CleanupIntensity.rawValue`; `nil` means "inherit the parent app override".
    var cleanupIntensity: String?
    /// `TranscriptionEngineKind.rawValue`; `nil` means "inherit the parent app override".
    var transcriptionEngine: String?
    /// See `AppOverride.hasLanguageOverride` — same reasoning, one layer down.
    var hasLanguageOverride: Bool = false
    var languageISOCode: String?

    init(urlPattern: String) {
        self.urlPattern = urlPattern
    }
}
