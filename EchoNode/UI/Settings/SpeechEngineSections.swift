import SwiftUI

/// Speech Engine selection and downloads: one card per engine, grouped into
/// "Best quality" (transcribes after you finish) and "Live text" (streams as
/// you speak). Selection lives on each card itself.
struct SpeechEngineSections: View {
    @Environment(AppDependencies.self) private var dependencies

    var body: some View {
        @Bindable var settings = dependencies.settings
        let experimentalNote = Text(
            """
            Experimental Speech Engines work but aren't offered by default while they're still being evaluated. \
            Nemotron (live multilingual streaming) is one.
            """
        )
        Section("Speech Engine") {
            Text("EchoNode downloads what it needs the first time, so the very first dictation may take a little longer.")
                .font(.callout)
                .foregroundStyle(.secondary)
            Toggle(isOn: $settings.showExperimentalEngines) {
                InfoLabel("Show experimental Speech Engines", experimentalNote)
            }
            .settingsAnchor(.dictation, "Show experimental Speech Engines")
        }
        .settingsAnchor(.dictation, "Speech Engine")
        ForEach(settings.groupedSelectableEngines, id: \.isLive) { group in
            Section {
                ForEach(group.engines, id: \.self) { kind in
                    EngineCard(kind: kind)
                }
            } header: {
                Text(group.isLive ? "Live text" : "Best quality")
            }
        }
    }
}

private struct EngineCard: View {
    let kind: TranscriptionEngineKind
    @Environment(AppDependencies.self) private var dependencies
    @State private var isConfirmingRemoval = false

    var body: some View {
        @Bindable var settings = dependencies.settings
        let status = dependencies.modelManager.status[kind] ?? .notDownloaded
        let isSelected = settings.transcriptionEngine == kind

        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top) {
                Button {
                    settings.transcriptionEngine = kind
                } label: {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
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
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                Spacer()
                actionButton(status)
            }
            EngineFeatureBadgeRow(kind: kind)
                .padding(.leading, 26)
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private func statusDetail(_ status: ModelStatus) -> some View {
        // Apple's engines have no EchoNode-managed download at the engine
        // level at all (AppleSpeechTranscriptionEngine's doc comment) —
        // `status` is always `.ready` for them, but that reads misleadingly
        // next to the other engines' real multi-hundred-MB downloads, so
        // they get their own caption instead of the generic "Ready" label.
        if kind.supports(.noDownload) {
            Text("Built into macOS — nothing to download")
        } else {
            switch status {
            case .notDownloaded:
                Text("Not downloaded yet")
            case let .downloading(progress):
                // Progress reports the file download only — loading the
                // model into memory afterward has no progress signal of its
                // own, so a full bar with nothing changing could look stuck.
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
        // No "Download"/"Remove Download" button for Apple's engines at
        // all — see `removeDownload`'s doc comment on `AppleSpeechTranscriptionEngine`
        // for why there's genuinely nothing here to trigger or undo.
        if kind.supports(.noDownload) {
            EmptyView()
        } else {
            switch status {
            case .notDownloaded:
                downloadButton
            case .failed:
                HStack {
                    downloadButton
                    if dependencies.modelManager.offersRemoveDownload(kind) {
                        removeDownloadControl
                    }
                }
            case .downloading:
                EmptyView()
            case .ready:
                removeDownloadControl
            }
        }
    }

    private var downloadButton: some View {
        Button("Download") {
            Task { await dependencies.modelManager.prepare(kind) }
        }
    }

    private var removeDownloadControl: some View {
        let isInUse = dependencies.modelManager.isInUse(kind)
        return VStack(alignment: .trailing, spacing: 2) {
            Button("Remove Download", role: .destructive) {
                isConfirmingRemoval = true
            }
            .tint(.red)
            .disabled(isInUse)
            if isInUse {
                Text("In use right now")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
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
