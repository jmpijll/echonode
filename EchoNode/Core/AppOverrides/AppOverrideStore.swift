import Foundation
import SwiftData

/// Thin wrapper around a `ModelContext` for per-app overrides (M8) —
/// mirrors `AppCategoryStore`'s shape. Resolution methods take the global
/// fallback value directly so call sites never need to know whether an
/// override exists.
@MainActor final class AppOverrideStore {
    private let context: ModelContext

    init(context: ModelContext) {
        self.context = context
    }

    func isDisabled(bundleID: String?) -> Bool {
        fetch(bundleID)?.isDisabled ?? false
    }

    func cleanupIntensity(forBundleID bundleID: String?, fallback: CleanupIntensity) -> CleanupIntensity {
        guard let raw = fetch(bundleID)?.cleanupIntensity else { return fallback }
        return CleanupIntensity(rawValue: raw) ?? fallback
    }

    func transcriptionEngine(forBundleID bundleID: String?, fallback: TranscriptionEngineKind) -> TranscriptionEngineKind {
        guard let raw = fetch(bundleID)?.transcriptionEngine else { return fallback }
        return TranscriptionEngineKind(rawValue: raw) ?? fallback
    }

    func language(forBundleID bundleID: String?, fallback: DictationLanguage) -> DictationLanguage {
        guard let override = fetch(bundleID), override.hasLanguageOverride else { return fallback }
        return DictationLanguage(isoCode: override.languageISOCode)
    }

    func allOverrides() -> [AppOverride] {
        (try? context.fetch(FetchDescriptor<AppOverride>(sortBy: [SortDescriptor(\.bundleID)]))) ?? []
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
