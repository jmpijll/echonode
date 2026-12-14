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
        if let existing = entries.first(where: { storedMatches($0, phrase: phrase) }) {
            // A row learned before trimming existed may still carry the
            // selection's trailing space; repair it when it is reinforced.
            if existing.isLearned {
                existing.phrase = phrase
            }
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
    /// Auto-learned rows are trimmed on read too, so a row stored before
    /// learning trimmed its input ("jimmy ") cannot swallow the following
    /// space at every later match. Manual rows are handed over untouched.
    func allReplacements() -> [PhraseReplacement] {
        let entries = (try? context.fetch(FetchDescriptor<DictionaryEntry>())) ?? []
        return entries.compactMap { entry in
            guard entry.isLearned else {
                return PhraseReplacement(phrase: entry.phrase, replacement: entry.correction)
            }
            let phrase = entry.phrase.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !phrase.isEmpty else { return nil }
            return PhraseReplacement(
                phrase: phrase, replacement: entry.correction.trimmingCharacters(in: .whitespacesAndNewlines)
            )
        }
    }

    /// Learned rows are compared trimmed (they may predate trimming); manual
    /// rows keep their exact text, since the user typed it deliberately.
    private func storedMatches(_ entry: DictionaryEntry, phrase: String) -> Bool {
        let stored = entry.isLearned
            ? entry.phrase.trimmingCharacters(in: .whitespacesAndNewlines)
            : entry.phrase
        return stored.caseInsensitiveCompare(phrase) == .orderedSame
    }

    private func save() {
        do {
            try context.save()
        } catch {
            Log.app.error("Failed to save dictionary entry: \(error.localizedDescription, privacy: .public)")
        }
    }
}
