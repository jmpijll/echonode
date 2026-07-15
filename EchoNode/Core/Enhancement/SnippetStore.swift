import SwiftData

/// Thin wrapper around a `ModelContext` for voice snippets — mirrors
/// `DictionaryStore`.
@MainActor final class SnippetStore {
    private let context: ModelContext

    init(context: ModelContext) {
        self.context = context
    }

    @discardableResult
    func add(trigger: String, expansion: String) -> VoiceSnippet {
        let snippet = VoiceSnippet(trigger: trigger, expansion: expansion)
        context.insert(snippet)
        save()
        return snippet
    }

    func delete(_ snippet: VoiceSnippet) {
        context.delete(snippet)
        save()
    }

    /// Current snippets as pipeline-ready replacements, for
    /// `EnhancementPipeline.process(_:dictionary:snippets:language:)`.
    func allReplacements() -> [PhraseReplacement] {
        let snippets = (try? context.fetch(FetchDescriptor<VoiceSnippet>())) ?? []
        return snippets.map { PhraseReplacement(phrase: $0.trigger, replacement: $0.expansion) }
    }

    private func save() {
        do {
            try context.save()
        } catch {
            Log.app.error("Failed to save voice snippet: \(error.localizedDescription, privacy: .public)")
        }
    }
}
