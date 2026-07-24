import FluidAudio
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

    /// M34, Settings → Experimental — `nil` unless the confidence-highlighting
    /// toggle was on for this dictation. `confidenceData` decode failure is
    /// treated the same as absence, not an error — this is a diagnostic
    /// feature, never load-bearing for anything else in History.
    ///
    /// M44 fix: Nemotron's `TokenTiming.confidence` is a hardcoded `1.0` in
    /// FluidAudio's own vendored source, not a real computed signal (see
    /// `docs/M44-VALIDATION-REPORT.md`'s "Remediation" §D) — every token
    /// always scores above the highlight threshold, so running the
    /// highlighter against it doesn't "find nothing uncertain," it *can't*
    /// find anything, ever. Skipping it here is the honest behavior: no
    /// highlight shown, rather than one that silently means nothing.
    private var confidenceTimings: [TokenTiming]? {
        guard entry.engine != TranscriptionEngineKind.nemotronStreaming.rawValue,
              let data = entry.confidenceData
        else { return nil }
        return try? JSONDecoder().decode([TokenTiming].self, from: data)
    }

    /// The timings describe `rawText` (pre-cleanup/polish), not `text` — see
    /// `CapturedDictation.tokenTimings`'s doc comment. Highlight whichever
    /// line is actually shown *as* that raw text: the "Originally" line when
    /// it's shown separately, or the primary line itself when `rawText` and
    /// `text` are the same (nothing reworded it).
    @ViewBuilder
    private func text(_ content: String, highlightAsRaw: Bool) -> some View {
        if highlightAsRaw, let timings = confidenceTimings {
            Text(ConfidenceHighlighter.highlighted(content, tokenTimings: timings))
        } else {
            Text(content)
        }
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
        // `persisted:` so a pre-M47 "appleSpeechStreaming" history entry still
        // renders as "Apple Speech" rather than losing its badge after the merge.
        if let engine = TranscriptionEngineKind(persisted: entry.engine) {
            parts.append(engine.displayName)
        }
        return parts.joined(separator: " · ")
    }

    /// `showsRawText`'s two branches map to which line the confidence
    /// timings (computed on `rawText`) actually apply to — see
    /// `CapturedDictation.tokenTimings`'s doc comment.
    @ViewBuilder
    private var rawTextLine: some View {
        if let timings = confidenceTimings {
            Text("Originally: \u{201C}")
                + Text(ConfidenceHighlighter.highlighted(entry.rawText, tokenTimings: timings))
                + Text(verbatim: "\u{201D}")
        } else {
            Text("Originally: \u{201C}\(entry.rawText)\u{201D}")
        }
    }

    var body: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 2) {
                text(entry.text, highlightAsRaw: !showsRawText)
                    .lineLimit(3)
                if showsRawText {
                    rawTextLine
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
