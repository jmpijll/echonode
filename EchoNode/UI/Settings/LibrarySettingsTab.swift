import SwiftData
import SwiftUI

/// The Library: dictation history with its Insights strip on top. One
/// `@Query` (newest first) feeds both the list and the stats, and the stats
/// come from a single `InsightsCache` snapshot per render.
struct LibrarySettingsTab: View {
    @Environment(AppDependencies.self) private var dependencies
    @Query(sort: \DictationHistoryEntry.timestamp, order: .reverse) private var entries: [DictationHistoryEntry]
    @State private var insightsCache = InsightsCache()
    @State private var searchText = ""
    @State private var isConfirmingClearAll = false

    private var filteredEntries: [DictationHistoryEntry] {
        guard !searchText.isEmpty else { return entries }
        // Match the original pre-cleanup text too — the user remembers what
        // they *said*, which cleanup/polish may have rewritten out of the
        // final text.
        return entries.filter {
            $0.text.localizedCaseInsensitiveContains(searchText)
                || $0.rawText.localizedCaseInsensitiveContains(searchText)
        }
    }

    var body: some View {
        let snapshot = insightsCache.snapshot(newestFirst: entries)
        VStack(spacing: 8) {
            if entries.isEmpty {
                ContentUnavailableView(
                    "No Dictations Yet",
                    systemImage: "clock.arrow.circlepath",
                    description: Text("Text you dictate will show up here.")
                )
                .frame(minHeight: 220)
            } else {
                if snapshot.insights.wordCount > 0 {
                    InsightsStrip(snapshot: snapshot)
                }

                TextField("Search dictations", text: $searchText)
                    .textFieldStyle(.roundedBorder)

                List {
                    ForEach(filteredEntries) { entry in
                        HistoryRow(entry: entry)
                    }
                    .onDelete(perform: delete)
                }
                .listStyle(.inset)
                .frame(minHeight: 220)

                HStack {
                    Spacer()
                    Button("Clear All", role: .destructive) { isConfirmingClearAll = true }
                }
            }
        }
        .padding(.vertical, 8)
        // Destructive, one click, no undo — confirm before it happens.
        .confirmationDialog(
            "Clear all dictation history?",
            isPresented: $isConfirmingClearAll,
            titleVisibility: .visible
        ) {
            Button("Clear All", role: .destructive) { dependencies.history.deleteAll() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes every recorded dictation. This can't be undone.")
        }
    }

    private func delete(at offsets: IndexSet) {
        for index in offsets {
            dependencies.history.delete(filteredEntries[index])
        }
    }
}
