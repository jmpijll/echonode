import Foundation
import SwiftData

/// Thin wrapper around a `ModelContext` for saved Transform presets (M16) —
/// mirrors `SnippetStore`/`DictionaryStore`.
@MainActor final class TransformStore {
    private let context: ModelContext

    init(context: ModelContext) {
        self.context = context
    }

    @discardableResult
    func add(name: String, instruction: String) -> TransformPreset {
        let nextOrder = (all().map(\.sortOrder).max() ?? -1) + 1
        let preset = TransformPreset(name: name, instruction: instruction, sortOrder: nextOrder)
        context.insert(preset)
        save()
        return preset
    }

    func delete(_ preset: TransformPreset) {
        context.delete(preset)
        save()
    }

    /// All saved presets, in creation order. No manual reordering in this
    /// first pass (M16) — same scope level as Dictionary/Snippets, neither
    /// of which support it either.
    func all() -> [TransformPreset] {
        (try? context.fetch(FetchDescriptor<TransformPreset>(sortBy: [SortDescriptor(\.sortOrder)]))) ?? []
    }

    private func save() {
        do {
            try context.save()
        } catch {
            Log.app.error("Failed to save transform preset: \(error.localizedDescription, privacy: .public)")
        }
    }
}
