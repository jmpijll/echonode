import Foundation
import SwiftData

/// Thin wrapper around a `ModelContext` for per-app overrides (M8), extended
/// with per-URL site rules nested under a browser's override (M19).
/// Resolution methods take the global fallback value directly so call sites
/// never need to know whether an override exists at any level — resolution
/// order is always **site rule → app override → global fallback**.
@MainActor final class AppOverrideStore {
    private let context: ModelContext

    init(context: ModelContext) {
        self.context = context
    }

    func isDisabled(bundleID: String?, url: String? = nil) -> Bool {
        guard let appOverride = fetch(bundleID) else { return false }
        if let siteRule = matchingURLOverride(appOverride, url: url), let value = siteRule.isDisabled {
            return value
        }
        return appOverride.isDisabled
    }

    func cleanupIntensity(forBundleID bundleID: String?, url: String? = nil, fallback: CleanupIntensity) -> CleanupIntensity {
        guard let appOverride = fetch(bundleID) else { return fallback }
        if let siteRule = matchingURLOverride(appOverride, url: url), let raw = siteRule.cleanupIntensity {
            return CleanupIntensity(rawValue: raw) ?? fallback
        }
        guard let raw = appOverride.cleanupIntensity else { return fallback }
        return CleanupIntensity(rawValue: raw) ?? fallback
    }

    func transcriptionEngine(
        forBundleID bundleID: String?, url: String? = nil, fallback: TranscriptionEngineKind
    ) -> TranscriptionEngineKind {
        guard let appOverride = fetch(bundleID) else { return fallback }
        if let siteRule = matchingURLOverride(appOverride, url: url), let raw = siteRule.transcriptionEngine {
            return TranscriptionEngineKind(persisted: raw) ?? fallback
        }
        guard let raw = appOverride.transcriptionEngine else { return fallback }
        // `persisted:` (not `rawValue:`), matching the site-rule branch above —
        // a real bug found in the M57 review: M47's own migration commit fixed
        // the site-rule branch to carry a retired engine selection (e.g. the
        // pre-merge "appleSpeechStreaming") forward, but missed this app-level
        // branch. A user with a per-app override set to that retired value
        // would silently fall back to the global default at dictation time —
        // while Settings' own picker binding (`AppOverridesSettingsTab
        // .transcriptionEngineBinding`, already `persisted:`-aware) kept
        // showing it correctly, so the override looked intact but silently
        // stopped applying.
        return TranscriptionEngineKind(persisted: raw) ?? fallback
    }

    func language(forBundleID bundleID: String?, url: String? = nil, fallback: DictationLanguage) -> DictationLanguage {
        guard let appOverride = fetch(bundleID) else { return fallback }
        if let siteRule = matchingURLOverride(appOverride, url: url), siteRule.hasLanguageOverride {
            return DictationLanguage(isoCode: siteRule.languageISOCode)
        }
        guard appOverride.hasLanguageOverride else { return fallback }
        return DictationLanguage(isoCode: appOverride.languageISOCode)
    }

    func allOverrides() -> [AppOverride] {
        (try? context.fetch(FetchDescriptor<AppOverride>(sortBy: [SortDescriptor(\.bundleID)]))) ?? []
    }

    /// The frontmost browser tab's URL for override resolution — but only
    /// when this app's override actually has site rules to match against
    /// (M25 review fix). Reading the URL costs a synchronous Apple Event
    /// round trip into the browser (`BrowserURLReader`, main thread, no
    /// timeout) and, on first use, triggers the macOS Automation permission
    /// prompt — a real price both coordinators were previously paying on
    /// *every* begin and end whenever any known browser was frontmost, even
    /// for the overwhelmingly common case of no site rules existing at all.
    /// Behavior-preserving: when no rules exist, `matchingURLOverride`
    /// could never match anything, so resolution with a `nil` URL is
    /// identical.
    func resolutionURL(forBundleID bundleID: String?) -> String? {
        guard let appOverride = fetch(bundleID), !appOverride.urlOverrides.isEmpty else { return nil }
        return BrowserURLReader.currentURL(forBundleID: bundleID)
    }

    /// Finds or creates the override record for `bundleID` and applies
    /// `mutate` to it. Unlike `DictionaryStore`'s entries, an override with
    /// every field back at its default is left in place rather than
    /// auto-pruned — the row stays visible so the user can keep adjusting
    /// it; explicit removal is `delete(_:)`.
    func update(bundleID: String, _ mutate: (AppOverride) -> Void) {
        let trimmed = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let override = fetch(trimmed) ?? {
            let created = AppOverride(bundleID: trimmed)
            context.insert(created)
            return created
        }()
        mutate(override)
        save()
    }

    func delete(_ override: AppOverride) {
        context.delete(override)
        save()
    }

    /// Finds or creates a site rule for `pattern` under `appOverride` (case-
    /// insensitively — `Gmail.com` and `gmail.com` are the same rule) and
    /// applies `mutate` to it, mirroring `update(bundleID:_:)`'s shape one
    /// layer down.
    func updateURLOverride(on appOverride: AppOverride, pattern: String, _ mutate: (URLOverride) -> Void) {
        let trimmed = pattern.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return }
        let override = appOverride.urlOverrides.first { $0.urlPattern.lowercased() == trimmed } ?? {
            let created = URLOverride(urlPattern: trimmed)
            context.insert(created)
            appOverride.urlOverrides.append(created)
            return created
        }()
        mutate(override)
        save()
    }

    func deleteURLOverride(_ override: URLOverride, from appOverride: AppOverride) {
        appOverride.urlOverrides.removeAll { $0 === override }
        context.delete(override)
        save()
    }

    /// The most specific matching site rule for `url`'s host — an exact
    /// host match, or `url`'s host being a subdomain of the rule's pattern
    /// (`mail.google.com` matches a `google.com` rule, but a `google.com`
    /// tab does not match a `mail.google.com` rule). When more than one
    /// rule matches, the longer (more specific) pattern wins.
    private func matchingURLOverride(_ appOverride: AppOverride, url: String?) -> URLOverride? {
        guard let url, let host = URLComponents(string: url)?.host?.lowercased() else { return nil }
        return appOverride.urlOverrides
            .filter { host == $0.urlPattern || host.hasSuffix(".\($0.urlPattern)") }
            .max { $0.urlPattern.count < $1.urlPattern.count }
    }

    private func fetch(_ bundleID: String?) -> AppOverride? {
        guard let bundleID else { return nil }
        let descriptor = FetchDescriptor<AppOverride>(predicate: #Predicate { $0.bundleID == bundleID })
        return (try? context.fetch(descriptor))?.first
    }

    private func save() {
        do {
            try context.save()
        } catch {
            Log.app.error("Failed to save app override: \(error.localizedDescription, privacy: .public)")
        }
    }
}
