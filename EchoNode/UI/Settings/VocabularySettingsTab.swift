import SwiftData
import SwiftUI

/// Terms to boost during transcription (M22, "ASR-level custom vocabulary")
/// — names, products, or jargon the ASR backends commonly mishear. Follows
/// `TransformsSettingsTab`/`DictionarySettingsTab`'s exact shape: an inline
/// add row plus a plain list, no drag reordering in this first pass.
struct VocabularySettingsTab: View {
    @Environment(AppDependencies.self) private var dependencies
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \VocabularyTerm.sortOrder) private var terms: [VocabularyTerm]

    @State private var newText = ""
    @State private var newAliases = ""
    @State private var isConfirmingRemoval = false

    private static let modelDisplayName = String(localized: "vocabulary-boosting")

    var body: some View {
        @Bindable var settings = dependencies.settings

        Form {
            Section {
                Toggle("Enable vocabulary boosting", isOn: $settings.vocabularyBoostingEnabled)
                    .onChange(of: settings.vocabularyBoostingEnabled) { _, enabled in
                        guard enabled else { return }
                        Task { await dependencies.vocabularyBoosting.prepare() }
                    }
                Text(
                    """
                    Corrects commonly-misheard names or jargon using the terms below. Parakeet and Nemotron need a \
                    one-time ~97.5 MB download the first time you turn this on; Apple Speech uses it immediately, \
                    no extra download. Whisper can't use vocabulary terms yet, so they have no effect while it is \
                    your Speech Engine. Off by default — this adds a small amount of processing time to every \
                    dictation.
                    """
                )
                .font(.callout)
                .foregroundStyle(.secondary)
                if settings.vocabularyBoostingEnabled {
                    downloadStatusRow
                }
            }

            Section {
                Text("Add a term for a name or word the transcript often gets wrong, with any common mishearings as aliases.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                TextField("Term (e.g. \u{201C}NVIDIA\u{201D})", text: $newText)
                    .textFieldStyle(.roundedBorder)
                TextField("Aliases, comma-separated (optional, e.g. \u{201C}in video, envidia\u{201D})", text: $newAliases)
                    .textFieldStyle(.roundedBorder)
                Button("Add Term", action: addTerm)
                    .disabled(trimmed(newText).isEmpty)
            }

            Section("Saved Terms") {
                if terms.isEmpty {
                    Text("No vocabulary terms saved yet.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(terms) { term in
                        VocabularyTermRow(term: term) {
                            modelContext.delete(term)
                            save()
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        // Self-heal (M25 review fix): if boosting is enabled but the CTC
        // model isn't loaded (fresh launch before the launch task finished,
        // or a previously failed download), visiting this tab retries —
        // `prepare()` no-ops when already loaded or already in flight.
        .task {
            if settings.vocabularyBoostingEnabled, !dependencies.vocabularyBoosting.isReady {
                await dependencies.vocabularyBoosting.prepare()
            }
        }
    }

    private var downloadStatusRow: some View {
        HStack {
            switch dependencies.vocabularyBoosting.status {
            case .notDownloaded:
                Text("Not downloaded yet")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            case .downloading:
                ProgressView().controlSize(.small)
                Text("Downloading…")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            case .ready:
                Label("Ready", systemImage: "checkmark.circle.fill")
                    .font(.callout)
                    .foregroundStyle(.green)
            case let .failed(message):
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.red)
            }
            Spacer()
            if case .ready = dependencies.vocabularyBoosting.status {
                Button("Remove Download", role: .destructive) {
                    isConfirmingRemoval = true
                }
                .confirmationDialog(
                    // Interpolated (not a fixed string) so this reuses the
                    // exact "Remove the downloaded %@ model?" catalog key
                    // `ModelsSettingsTab` already localizes, instead of
                    // adding a near-duplicate string.
                    "Remove the downloaded \(Self.modelDisplayName) model?",
                    isPresented: $isConfirmingRemoval,
                    titleVisibility: .visible
                ) {
                    Button("Remove Download", role: .destructive) {
                        dependencies.vocabularyBoosting.removeDownload()
                    }
                    Button("Cancel", role: .cancel) {}
                }
            }
        }
    }

    private func addTerm() {
        dependencies.vocabulary.add(text: trimmed(newText), aliasesText: trimmed(newAliases))
        newText = ""
        newAliases = ""
    }

    private func trimmed(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func save() {
        try? modelContext.save()
    }
}

private struct VocabularyTermRow: View {
    let term: VocabularyTerm
    let onDelete: () -> Void

    var body: some View {
        HStack {
            VStack(alignment: .leading) {
                Text(term.text).fontWeight(.medium)
                if !term.aliases.isEmpty {
                    Text(term.aliases.joined(separator: ", "))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer()
            Button(role: .destructive, action: onDelete) {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
        }
    }
}
