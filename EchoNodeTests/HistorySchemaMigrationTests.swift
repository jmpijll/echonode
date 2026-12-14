@testable import EchoNode
import Foundation
import SwiftData
import Testing

/// The `DictationHistoryEntry` model as it was before `audioFileName` existed,
/// under the same entity name, so a store written with it is what an existing
/// user has on disk.
private enum SchemaBeforeKeptRecordings {
    @Model
    final nonisolated class DictationHistoryEntry {
        var text: String
        var rawText: String = ""
        var timestamp: Date
        var targetAppBundleID: String?
        var duration: TimeInterval
        var engine: String
        var confidenceData: Data?

        init(text: String, timestamp: Date, duration: TimeInterval, engine: String) {
            self.text = text
            self.timestamp = timestamp
            self.duration = duration
            self.engine = engine
        }
    }
}

@MainActor
struct HistorySchemaMigrationTests {
    @Test func aStoreWrittenBeforeKeptRecordingsOpensWithItsRowsIntact() throws {
        let directory = try GeneratedAudioFile.makeDirectory()
        let storeURL = directory.appending(path: "old.store", directoryHint: .notDirectory)
        let stamp = Date(timeIntervalSince1970: 1_700_000_000)

        do {
            let oldSchema = Schema([SchemaBeforeKeptRecordings.DictationHistoryEntry.self])
            let oldConfiguration = ModelConfiguration(schema: oldSchema, url: storeURL)
            let oldContainer = try ModelContainer(for: oldSchema, configurations: oldConfiguration)
            let oldRow = SchemaBeforeKeptRecordings.DictationHistoryEntry(
                text: "written long ago", timestamp: stamp, duration: 2.5, engine: "parakeet"
            )
            oldContainer.mainContext.insert(oldRow)
            try oldContainer.mainContext.save()
        }

        let newSchema = Schema([DictationHistoryEntry.self])
        let container = try ModelContainer(for: newSchema, configurations: ModelConfiguration(schema: newSchema, url: storeURL))
        let rows = try container.mainContext.fetch(FetchDescriptor<DictationHistoryEntry>())

        #expect(rows.count == 1)
        #expect(rows.first?.text == "written long ago")
        #expect(rows.first?.timestamp == stamp)
        #expect(rows.first?.duration == 2.5)
        #expect(rows.first?.audioFileName == nil)
        #expect(rows.first?.recoveryID == nil)

        // The migrated store accepts the new fields.
        rows.first?.audioFileName = "1700000000-X.m4a"
        rows.first?.recoveryID = "recovery-claimed-1.raw"
        try container.mainContext.save()
        let reread = try ModelContext(container).fetch(FetchDescriptor<DictationHistoryEntry>())
        #expect(reread.first?.audioFileName == "1700000000-X.m4a")
        #expect(reread.first?.recoveryID == "recovery-claimed-1.raw")
    }
}
