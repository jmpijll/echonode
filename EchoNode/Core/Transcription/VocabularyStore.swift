import Foundation
import SwiftData

/// Thin wrapper around a `ModelContext` for saved vocabulary terms —
/// mirrors `TransformStore`/`SnippetStore`/`DictionaryStore`.
@MainActor final class VocabularyStore {
    private let context: ModelContext

    init(context: ModelContext) {
        self.context = context
    }

    @discardableResult
    func add(text: String, aliasesText: String = "") -> VocabularyTerm {
        let nextOrder = (all().map(\.sortOrder).max() ?? -1) + 1
        let term = VocabularyTerm(text: text, aliasesText: aliasesText, sortOrder: nextOrder)
        context.insert(term)
        save()
        return term
    }

    /// The most learned words kept; boosting a very long list helps less than
    /// it costs, and a runaway list is the user's to clear, not ours to grow.
    static let maxLearnedTerms = 100

    /// Adds `word` as a learned term, unless it is already a saved term or
    /// alias (in any letter case or accent) or the learned list is full.
    /// Returns whether it was added.
    @discardableResult
    func learn(_ word: String) -> Bool {
        let existing = all()
        let key = Self.comparisonKey(word)
        guard !key.isEmpty, existing.filter(\.isLearned).count < Self.maxLearnedTerms,
              !existing.contains(where: { term in
                  ([term.text] + term.aliases).contains { Self.comparisonKey($0) == key }
              })
        else {
            return false
        }
        let nextOrder = (existing.map(\.sortOrder).max() ?? -1) + 1
        context.insert(VocabularyTerm(text: word, sortOrder: nextOrder, isLearned: true))
        save()
        return true
    }

    func removeAllLearned() {
        for term in all() where term.isLearned {
            context.delete(term)
        }
        save()
    }

    private static func comparisonKey(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    func delete(_ term: VocabularyTerm) {
        context.delete(term)
        save()
    }

    /// All saved terms, in creation order. No manual reordering, same scope
    /// level as Dictionary/Snippets/Transforms.
    func all() -> [VocabularyTerm] {
        (try? context.fetch(FetchDescriptor<VocabularyTerm>(sortBy: [SortDescriptor(\.sortOrder)]))) ?? []
    }

    /// `all()` converted to the plain `Sendable` snapshot the transcription
    /// engines actually consume — mirrors `DictionaryStore.allReplacements()`
    /// /`SnippetStore.allReplacements()`'s same SwiftData-model-to-plain-
    /// value-type conversion.
    func allTerms() -> [VocabularyBoostTerm] {
        all().map { VocabularyBoostTerm(text: $0.text, aliases: $0.aliases) }
    }

    private func save() {
        do {
            try context.save()
        } catch {
            Log.app.error("Failed to save vocabulary term: \(error.localizedDescription, privacy: .public)")
        }
    }
}
