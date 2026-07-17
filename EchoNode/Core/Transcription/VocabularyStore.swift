import Foundation
import SwiftData

/// Thin wrapper around a `ModelContext` for saved vocabulary terms (M22) —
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
