import SwiftData

/// Thin wrapper around a `ModelContext` for personal dictionary entries —
/// keeps SwiftData specifics out of `DictationCoordinator` and gives tests
/// an in-memory container to exercise against.
@MainActor final class DictionaryStore {
    private let context: ModelContext

    init(context: ModelContext) {
        self.context = context
    }

    @discardableResult
    func add(phrase: String, correction: String) -> DictionaryEntry {
        let entry = DictionaryEntry(phrase: phrase, correction: correction)
        context.insert(entry)
        save()
        return entry
    }

    func delete(_ entry: DictionaryEntry) {
        context.delete(entry)
        save()
    }

    /// Current entries as pipeline-ready replacements, for
    /// `EnhancementPipeline.process(_:dictionary:snippets:)`.
    func allReplacements() -> [PhraseReplacement] {
        let entries = (try? context.fetch(FetchDescriptor<DictionaryEntry>())) ?? []
        return entries.map { PhraseReplacement(phrase: $0.phrase, replacement: $0.correction) }
    }

    private func save() {
        do {
            try context.save()
        } catch {
            Log.app.error("Failed to save dictionary entry: \(error.localizedDescription, privacy: .public)")
        }
    }
}
