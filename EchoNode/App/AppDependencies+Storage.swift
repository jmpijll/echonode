import SwiftData

/// Persistent and in-memory storage share one schema and the same fallback.
extension AppDependencies {
    private static let persistentModels: [any PersistentModel.Type] = [
        DictationHistoryEntry.self, DictionaryEntry.self, VoiceSnippet.self, AppCategoryAssignment.self,
        AppOverride.self, URLOverride.self, TransformPreset.self, VocabularyTerm.self
    ]

    /// The on-disk container, or an in-memory one when asked for or when the
    /// store cannot be opened.
    static func makeModelContainer(inMemory: Bool = false) -> ModelContainer {
        let schema = Schema(persistentModels)
        if !inMemory {
            do {
                return try ModelContainer(for: schema)
            } catch {
                // A corrupt or inaccessible on-disk store must never keep
                // dictation itself from working; fall back to in-memory (nothing
                // persists across launches) rather than crashing at launch.
                Log.app.error("Falling back to an in-memory data store: \(error.localizedDescription, privacy: .public)")
            }
        }
        // An in-memory container for these simple models cannot realistically fail.
        // swiftlint:disable:next force_try
        return try! ModelContainer(for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    }
}
