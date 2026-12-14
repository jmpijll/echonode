import SwiftData

/// Persistent and in-memory storage share one schema and the same fallback.
extension AppDependencies {
    /// Result of opening the app's SwiftData container, carrying whether it is
    /// backed only by volatile in-memory storage.
    struct StorageContainer {
        let container: ModelContainer
        let isVolatile: Bool
    }

    private static let persistentModels: [any PersistentModel.Type] = [
        DictationHistoryEntry.self, DictionaryEntry.self, VoiceSnippet.self, AppCategoryAssignment.self,
        AppOverride.self, URLOverride.self, TransformPreset.self, VocabularyTerm.self
    ]

    /// The on-disk container, or an in-memory fallback when asked for or when
    /// the on-disk store cannot be opened. Never traps with `try!`: falls back
    /// through an in-memory full-schema store and then a minimal empty-schema
    /// store with explicit fault logging.
    static func makeStorageContainer(
        inMemory: Bool = false,
        openPersistent: (Schema) throws -> ModelContainer = { try ModelContainer(for: $0) },
        openInMemory: (Schema) throws -> ModelContainer = {
            try ModelContainer(for: $0, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        },
        openMinimal: () throws -> ModelContainer = {
            try ModelContainer(for: Schema([]), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        }
    ) -> StorageContainer {
        let schema = Schema(persistentModels)
        if !inMemory {
            do {
                return try StorageContainer(container: openPersistent(schema), isVolatile: false)
            } catch {
                // A corrupt or inaccessible on-disk store must never keep
                // dictation itself from working; fall back to in-memory (nothing
                // persists across launches) rather than crashing at launch.
                Log.app.error("Falling back to an in-memory data store: \(error.localizedDescription, privacy: .public)")
            }
        }
        do {
            return try StorageContainer(container: openInMemory(schema), isVolatile: true)
        } catch {
            Log.app.fault(
                "In-memory data store failed to initialize; falling back to minimal store: \(error.localizedDescription, privacy: .public)"
            )
        }
        do {
            return try StorageContainer(container: openMinimal(), isVolatile: true)
        } catch {
            Log.app.fault("Minimal in-memory data store failed to initialize: \(error.localizedDescription, privacy: .public)")
            fatalError("EchoNode could not initialize any SwiftData container: \(error.localizedDescription)")
        }
    }

    /// Convenience wrapper returning only the `ModelContainer`.
    static func makeModelContainer(inMemory: Bool = false) -> ModelContainer {
        makeStorageContainer(inMemory: inMemory).container
    }

    static func resolveStorage(modelContainer: ModelContainer?, isUsingVolatileStorage: Bool?) -> StorageContainer {
        if let modelContainer {
            return StorageContainer(container: modelContainer, isVolatile: isUsingVolatileStorage ?? false)
        }
        let opened = makeStorageContainer()
        return StorageContainer(container: opened.container, isVolatile: isUsingVolatileStorage ?? opened.isVolatile)
    }
}
