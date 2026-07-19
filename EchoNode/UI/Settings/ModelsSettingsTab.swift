import SwiftUI

/// Transcription mode selection and downloads.
struct ModelsSettingsTab: View {
    @Environment(AppDependencies.self) private var dependencies

    var body: some View {
        @Bindable var settings = dependencies.settings

        Form {
            Section {
                Picker("Transcription mode", selection: $settings.transcriptionEngine) {
                    ForEach(TranscriptionEngineKind.allCases, id: \.self) { kind in
                        Text(kind.displayName).tag(kind)
                    }
                }
                .pickerStyle(.radioGroup)
            }

            // M32: each row now also shows its own `summary`, not just the
            // currently-selected engine's — so this doubles as a side-by-side
            // comparison instead of only explaining the choice after the fact.
            Section {
                ForEach(TranscriptionEngineKind.allCases, id: \.self) { kind in
                    EngineStatusRow(kind: kind)
                }
            } footer: {
                Text("EchoNode downloads what it needs the first time, so the very first dictation may take a little longer.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

private struct EngineStatusRow: View {
    let kind: TranscriptionEngineKind
    @Environment(AppDependencies.self) private var dependencies
    @State private var isConfirmingRemoval = false

    var body: some View {
        let status = dependencies.modelManager.status[kind] ?? .notDownloaded

        HStack {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(kind.displayName)
                    Text(kind.technicalName)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                Text(kind.summary)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                statusDetail(status)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            actionButton(status)
        }
    }

    @ViewBuilder
    private func statusDetail(_ status: ModelStatus) -> some View {
        // Apple's engine has no EchoNode-managed download at the engine
        // level at all (AppleSpeechTranscriptionEngine's doc comment) —
        // `status` is always `.ready` for it, but that reads misleadingly
        // next to the other three engines' real multi-hundred-MB downloads,
        // so it gets its own caption instead of the generic "Ready" label.
        if kind == .appleSpeech {
            Text("Built into macOS — nothing to download")
        } else {
            switch status {
            case .notDownloaded:
                Text("Not downloaded yet")
            case let .downloading(progress):
                // Progress reports the file download only — loading the
                // model into memory afterward has no progress signal of its
                // own, so a full bar with nothing changing could look stuck
                // (M13).
                if progress >= 0.999 {
                    Label("Finishing setup…", systemImage: "gearshape")
                } else {
                    ProgressView(value: progress)
                        .frame(width: 160)
                }
            case .ready:
                Label("Ready", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            case let .failed(message):
                Label(message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
            }
        }
    }

    @ViewBuilder
    private func actionButton(_ status: ModelStatus) -> some View {
        // No "Download"/"Remove Download" button for Apple's engine at
        // all — see `removeDownload`'s doc comment on `AppleSpeechTranscriptionEngine`
        // for why there's genuinely nothing here to trigger or undo.
        if kind == .appleSpeech {
            EmptyView()
        } else {
            switch status {
            case .notDownloaded, .failed:
                Button("Download") {
                    Task { await dependencies.modelManager.prepare(kind) }
                }
            case .downloading:
                EmptyView()
            case .ready:
                Button("Remove Download", role: .destructive) {
                    isConfirmingRemoval = true
                }
                .confirmationDialog(
                    "Remove the downloaded \(kind.displayName) model?",
                    isPresented: $isConfirmingRemoval,
                    titleVisibility: .visible
                ) {
                    Button("Remove Download", role: .destructive) {
                        Task { await dependencies.modelManager.removeDownload(kind) }
                    }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("This frees up disk space. You can download it again anytime.")
                }
            }
        }
    }
}
