import SwiftData
import SwiftUI

/// Searchable dictation history: read via SwiftData `@Query` against the
/// shared `ModelContainer` attached to the Settings scene.
struct HistorySettingsTab: View {
    @Environment(AppDependencies.self) private var dependencies
    @Query(sort: \DictationHistoryEntry.timestamp, order: .reverse) private var entries: [DictationHistoryEntry]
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
        VStack(spacing: 8) {
            if entries.isEmpty {
                ContentUnavailableView(
                    "No Dictations Yet",
                    systemImage: "clock.arrow.circlepath",
                    description: Text("Text you dictate will show up here.")
                )
                .frame(minHeight: 220)
            } else {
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
        // Destructive, one click, no undo (M11) — confirm before it happens.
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

private struct HistoryRow: View {
    let entry: DictationHistoryEntry

    /// Only worth a second line when it actually differs — most of the time
    /// cleanup/polish barely touches the transcript, so showing an identical
    /// raw line under every entry would just be noise.
    private var showsRawText: Bool {
        !entry.rawText.isEmpty && entry.rawText != entry.text
    }

    /// App name, duration, and engine (M13) — all three were already
    /// recorded per entry but never shown anywhere.
    private var metadataLine: String {
        var parts: [String] = []
        if let bundleID = entry.targetAppBundleID {
            parts.append(InstalledApplicationDirectory.displayName(forBundleID: bundleID))
        }
        if entry.duration > 0 {
            parts.append("\(entry.duration.formatted(.number.precision(.fractionLength(1))))s")
        }
        if let engine = TranscriptionEngineKind(rawValue: entry.engine) {
            parts.append(engine.displayName)
        }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.text)
                    .lineLimit(3)
                if showsRawText {
                    Text("Originally: \u{201C}\(entry.rawText)\u{201D}")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .lineLimit(2)
                }
                HStack(spacing: 4) {
                    if !metadataLine.isEmpty {
                        Text(metadataLine)
                        Text("·")
                    }
                    Text(entry.timestamp, format: .dateTime)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer()
            if showsRawText {
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(entry.rawText, forType: .string)
                } label: {
                    Image(systemName: "doc.on.doc.fill")
                }
                .buttonStyle(.borderless)
                .help("Copy the original, pre-cleanup text")
            }
            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(entry.text, forType: .string)
            } label: {
                Image(systemName: "doc.on.doc")
            }
            .buttonStyle(.borderless)
            .help("Copy")
        }
    }
}
