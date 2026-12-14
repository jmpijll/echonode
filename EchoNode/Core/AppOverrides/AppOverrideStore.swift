import Foundation
import SwiftData

/// Thin wrapper around a `ModelContext` for per-app overrides, extended
/// with per-URL site rules nested under a browser's override.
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
        if let value = matchingURLOverrides(appOverride, url: url).compactMap(\.isDisabled).first {
            return value
        }
        return appOverride.isDisabled
    }

    func cleanupIntensity(forBundleID bundleID: String?, url: String? = nil, fallback: CleanupIntensity) -> CleanupIntensity {
        guard let appOverride = fetch(bundleID) else { return fallback }
        if let raw = matchingURLOverrides(appOverride, url: url).compactMap(\.cleanupIntensity).first {
            return CleanupIntensity(rawValue: raw) ?? fallback
        }
        guard let raw = appOverride.cleanupIntensity else { return fallback }
        return CleanupIntensity(rawValue: raw) ?? fallback
    }

    func transcriptionEngine(
        forBundleID bundleID: String?, url: String? = nil, fallback: TranscriptionEngineKind
    ) -> TranscriptionEngineKind {
        guard let appOverride = fetch(bundleID) else { return fallback }
        if let raw = matchingURLOverrides(appOverride, url: url).compactMap(\.transcriptionEngine).first {
            return TranscriptionEngineKind(persisted: raw) ?? fallback
        }
        guard let raw = appOverride.transcriptionEngine else { return fallback }
        // `persisted:` (not `rawValue:`), matching the site-rule branch above —
        // so a retired engine selection (e.g. "appleSpeechStreaming") carries
        // forward. With `rawValue:` a per-app override set to a retired value
        // would silently fall back to the global default at dictation time
        // while Settings' own picker binding (`AppOverrideRow
        // .transcriptionEngineBinding`, also `persisted:`-aware) kept showing
        // it, so the override would look intact but stop applying.
        return TranscriptionEngineKind(persisted: raw) ?? fallback
    }

    func language(forBundleID bundleID: String?, url: String? = nil, fallback: DictationLanguage) -> DictationLanguage {
        guard let appOverride = fetch(bundleID) else { return fallback }
        if let siteRule = matchingURLOverrides(appOverride, url: url).first(where: \.hasLanguageOverride) {
            return DictationLanguage(isoCode: siteRule.languageISOCode)
        }
        guard appOverride.hasLanguageOverride else { return fallback }
        return DictationLanguage(isoCode: appOverride.languageISOCode)
    }

    func hasLanguageOverride(forBundleID bundleID: String?, url: String? = nil) -> Bool {
        guard let appOverride = fetch(bundleID) else { return false }
        return matchingURLOverrides(appOverride, url: url).contains(where: \.hasLanguageOverride) || appOverride.hasLanguageOverride
    }

    /// The frontmost browser tab's URL for override resolution — but only
    /// when this app's override actually has site rules to match against.
    /// Reading the URL costs a synchronous Apple Event round trip into the
    /// browser (`BrowserURLReader`, main thread, 1-second Apple Event timeout)
    /// and, on first use, triggers the macOS Automation permission prompt —
    /// too much to pay on every begin and end when no site rules exist. With
    /// no rules, `matchingURLOverrides` could never match anything, so
    /// resolving with a `nil` URL is identical.
    func resolutionURL(forBundleID bundleID: String?) -> String? {
        guard let appOverride = fetch(bundleID), !appOverride.urlOverrides.isEmpty else { return nil }
        return BrowserURLReader.currentURL(forBundleID: bundleID)
    }

    private nonisolated static let invalidHostCharacters = CharacterSet(charactersIn: "@/?#")
        .union(.whitespacesAndNewlines)
        .union(.controlCharacters)

    /// Extracts a clean lowercased host from a typed or pasted site pattern
    /// (e.g. `"https://mail.google.com/inbox"`, `"mail.google.com/inbox"`,
    /// or `"mail.google.com."` → `"mail.google.com"`). Returns `nil` when no
    /// valid host can be extracted.
    nonisolated static func normalizedHostPattern(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let candidate = hasLeadingScheme(trimmed) ? trimmed : "https://\(trimmed)"
        guard let rawHost = URLComponents(string: candidate)?.host else { return nil }
        return validatedHost(rawHost)
    }

    private nonisolated static func validatedHost(_ rawHost: String) -> String? {
        let host = rawHost.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        guard !host.isEmpty, host.rangeOfCharacter(from: Self.invalidHostCharacters) == nil else { return nil }
        return host
    }

    /// Checks for a leading RFC 3986 scheme (`^[A-Za-z][A-Za-z0-9+.-]*://`) so
    /// a `"://"` inside a query string (e.g. `example.com/path?next=https://other`)
    /// is not mistaken for a scheme.
    private nonisolated static func hasLeadingScheme(_ string: String) -> Bool {
        guard let delimiter = string.range(of: "://") else { return false }
        let scheme = string[..<delimiter.lowerBound]
        guard let first = scheme.first, first.isASCII, first.isLetter else { return false }
        return scheme.dropFirst().allSatisfy { char in
            char.isASCII && (char.isLetter || char.isNumber || char == "+" || char == "-" || char == ".")
        }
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

    /// Finds or creates a site rule for `pattern` under `appOverride` (after
    /// normalizing pasted URLs/paths/casing — `https://Gmail.com/inbox` and
    /// `gmail.com` are the same rule) and applies `mutate` to it, mirroring
    /// `update(bundleID:_:)`'s shape one layer down.
    func updateURLOverride(on appOverride: AppOverride, pattern: String, _ mutate: (URLOverride) -> Void) {
        guard let normalized = Self.normalizedHostPattern(pattern) else { return }
        let override = appOverride.urlOverrides.first {
            (Self.normalizedHostPattern($0.urlPattern) ?? $0.urlPattern.lowercased()) == normalized
        } ?? {
            let created = URLOverride(urlPattern: normalized)
            context.insert(created)
            appOverride.urlOverrides.append(created)
            return created
        }()
        mutate(override)
        save()
    }

    /// Mutates an existing site rule by object identity so legacy stores holding
    /// duplicate normalized patterns (e.g. `example.com` and `example.com.`)
    /// always edit the exact row the user interacted with.
    func updateURLOverride(_ rule: URLOverride, _ mutate: (URLOverride) -> Void) {
        mutate(rule)
        save()
    }

    func deleteURLOverride(_ override: URLOverride, from appOverride: AppOverride) {
        appOverride.urlOverrides.removeAll { $0 === override }
        context.delete(override)
        save()
    }

    /// All matching site rules for `url`'s host, sorted longest-first (most
    /// specific to least specific) — an exact host match, or `url`'s host
    /// being a subdomain of the rule's pattern (`mail.google.com` matches
    /// both `mail.google.com` and `google.com`, in that order, while a
    /// `google.com` tab does not match `mail.google.com`). Equal-length
    /// legacy duplicates tie-break deterministically, preferring an exact
    /// canonical `urlPattern == normalized` match and then lexical order.
    private func matchingURLOverrides(_ appOverride: AppOverride, url: String?) -> [URLOverride] {
        guard let url,
              let rawHost = URLComponents(string: url)?.host,
              let host = Self.validatedHost(rawHost)
        else { return [] }
        return appOverride.urlOverrides
            .compactMap { rule -> (rule: URLOverride, pattern: String)? in
                guard let pattern = Self.normalizedHostPattern(rule.urlPattern) else { return nil }
                guard host == pattern || host.hasSuffix(".\(pattern)") else { return nil }
                return (rule, pattern)
            }
            .sorted { lhs, rhs in
                if lhs.pattern.count != rhs.pattern.count {
                    return lhs.pattern.count > rhs.pattern.count
                }
                let lhsCanonical = lhs.rule.urlPattern == lhs.pattern
                let rhsCanonical = rhs.rule.urlPattern == rhs.pattern
                if lhsCanonical != rhsCanonical {
                    return lhsCanonical
                }
                return lhs.rule.urlPattern < rhs.rule.urlPattern
            }
            .map(\.rule)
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
