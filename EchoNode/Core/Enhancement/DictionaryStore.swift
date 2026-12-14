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

    /// Records an auto-learned correction (`CorrectionHeuristic`, from
    /// Command Mode). Updates an existing case-insensitive match rather than
    /// creating a duplicate; a same-named manual entry gets flagged learned
    /// too once its correction is reinforced this way. Surrounding whitespace
    /// is dropped, and nothing is recorded when either side is blank.
    @discardableResult
    func learn(phrase: String, correction: String) -> DictionaryEntry? {
        let phrase = phrase.trimmingCharacters(in: .whitespacesAndNewlines)
        let correction = correction.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !phrase.isEmpty, !correction.isEmpty else { return nil }
        let entries = (try? context.fetch(FetchDescriptor<DictionaryEntry>())) ?? []
        if let existing = entries.first(where: { $0.phrase.caseInsensitiveCompare(phrase) == .orderedSame }) {
            existing.correction = correction
            existing.isLearned = true
            save()
            return existing
        }
        let entry = DictionaryEntry(phrase: phrase, correction: correction, isLearned: true)
        context.insert(entry)
        save()
        return entry
    }

    /// Current entries as pipeline-ready replacements, for
    /// `EnhancementPipeline.process(_:dictionary:snippets:language:)`.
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
