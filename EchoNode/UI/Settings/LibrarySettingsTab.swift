import SwiftData
import SwiftUI

/// The Library: dictation history with its Insights strip on top. One
/// `@Query` (newest first) feeds the list, which renders immediately; the
/// stats are computed off the main actor by `InsightsStore` and fill in when
/// ready (the Coach only once it is expanded).
struct LibrarySettingsTab: View {
    @Environment(AppDependencies.self) private var dependencies
    @Query(sort: \DictationHistoryEntry.timestamp, order: .reverse) private var entries: [DictationHistoryEntry]
    @State private var showsCoach = false
    @State private var searchText = ""
    @State private var isConfirmingClearAll = false
    @State private var historyErrorMessage: String?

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

    /// Changes whenever the stats need another look: history changed, or the
    /// Coach was expanded.
    private struct StatsRequest: Hashable {
        let count: Int
        let newestTimestamp: Date?
        let textEdits: Int
        let showsCoach: Bool
    }

    var body: some View {
        let insights = dependencies.insights
        @Bindable var retranscription = dependencies.retranscription
        VStack(spacing: 8) {
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    if dependencies.isUsingVolatileStorage {
                        Label(
                            "History isn't saving to disk right now. Dictations from this session won't be kept after EchoNode quits.",
                            systemImage: "exclamationmark.triangle.fill"
                        )
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    if insights.lastLoadFailed {
                        Label("Stats are temporarily unavailable.", systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if entries.isEmpty {
                        ContentUnavailableView(
                            "No Dictations Yet",
                            systemImage: "clock.arrow.circlepath",
                            description: Text("Text you dictate will show up here.")
                        )
                        .frame(maxWidth: .infinity, minHeight: 160)
                        .settingsAnchor(.library, dependencies.microphoneSectionRequest.target.label)
                    } else {
                        if let snapshot = insights.snapshot {
                            if snapshot.insights.wordCount > 0 {
                                InsightsStrip(snapshot: snapshot, coach: insights.coach, showsCoach: $showsCoach)
                                    .settingsAnchor(
                                        .library,
                                        !snapshot.coachHasEnoughData && coachLabels
                                            .contains(dependencies.microphoneSectionRequest.target.label) ? dependencies
                                            .microphoneSectionRequest.target.label : "Insights fallback"
                                    )
                            }
                        } else if !insights.lastLoadFailed {
                            InsightsStripPlaceholder()
                        }
                        TextField("Search dictations", text: $searchText)
                            .settingsAnchor(.library, "Search dictations")
                            .textFieldStyle(.roundedBorder)
                        HStack {
                            Spacer()
                            Button("Clear All", role: .destructive) { isConfirmingClearAll = true }
                                .settingsAnchor(.library, "Clear All")
                        }
                    }
                    Divider()
                    KeepRecordingsSection()
                }
                .padding(.vertical, 8)
            }
            .frame(maxHeight: 260)
            if !entries.isEmpty {
                List {
                    ForEach(filteredEntries) { entry in
                        HistoryRow(entry: entry)
                    }
                    .onDelete(perform: delete)
                }
                .listStyle(.inset)
                .frame(minHeight: 220)
            }
        }
        .task(
            id: StatsRequest(
                count: entries.count, newestTimestamp: entries.first?.timestamp, textEdits: dependencies.history.textEdits,
                showsCoach: showsCoach
            )
        ) {
            insights.update(
                historyKey: HistoryKey(
                    count: entries.count, newestTimestamp: entries.first?.timestamp, edits: dependencies.history.textEdits
                ),
                coachDemanded: showsCoach
            )
        }
        .onAppear { revealCoach() }
        .onChange(of: dependencies.microphoneSectionRequest.count) { revealCoach() }
        .onDisappear {
            insights.stop()
            dependencies.recordingPlayer.stop()
        }
        .sheet(item: $retranscription.candidate) { candidate in
            RetranscriptionResultSheet(candidate: candidate)
        }
        .alert(
            "Couldn't transcribe again",
            isPresented: Binding(
                get: { retranscription.failureMessage != nil }, set: {
                    if !$0 {
                        retranscription.failureMessage = nil
                    }
                }
            )
        ) {
            Button("OK") {}
        } message: {
            Text(retranscription.failureMessage ?? "")
        }
        .alert(
            "Couldn't update History",
            isPresented: Binding(
                get: { historyErrorMessage != nil },
                set: {
                    if !$0 {
                        historyErrorMessage = nil
                    }
                }
            )
        ) {
            Button("OK") {}
        } message: {
            Text(historyErrorMessage ?? "")
        }
        // Destructive, one click, no undo — confirm before it happens.
        .confirmationDialog(
            "Clear all dictation history?",
            isPresented: $isConfirmingClearAll,
            titleVisibility: .visible
        ) {
            Button("Clear All", role: .destructive) {
                dependencies.recordingPlayer.stop()
                Task {
                    if await !dependencies.history.deleteAll() {
                        historyErrorMessage = String(localized: "Dictation history could not be cleared. Try again.")
                    }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes every recorded dictation. This can't be undone.")
        }
    }

    private var coachLabels: Set<String> {
        ["Coach", "Filler words", "Self-corrections", "Pace", "Words you correct most"]
    }

    private func revealCoach() {
        let request = dependencies.microphoneSectionRequest
        if request.isPending, request.target.tab == .library, coachLabels.contains(request.target.label) {
            showsCoach = true
        }
    }

    private func delete(at offsets: IndexSet) {
        dependencies.recordingPlayer.stop()
        var failed = false
        for index in offsets where !dependencies.history.delete(filteredEntries[index]) {
            failed = true
        }
        if failed {
            historyErrorMessage = String(localized: "That dictation could not be deleted from History. Try again.")
        }
    }
}
