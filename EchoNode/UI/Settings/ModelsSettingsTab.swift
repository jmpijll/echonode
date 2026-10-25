import SwiftUI

/// Speech Engine selection and downloads.
struct ModelsSettingsTab: View {
    @Environment(AppDependencies.self) private var dependencies

    var body: some View {
        @Bindable var settings = dependencies.settings
        Form {
            // Selection lives on each card itself (M39 fix) — a separate
            // radio-group picker above these same cards duplicated the
            // choice in two places and made the whole tab read as two
            // disconnected controls (pick here, then read about it below).
            // Grouped into "Live text" / "Best quality" (M47 follow-up) —
            // a soft filter only: both groups always show every matching
            // engine, `preferLiveTextEngines` just orders which comes first.
            ForEach(settings.groupedSelectableEngines, id: \.isLive) { group in
                Section {
                    ForEach(group.engines, id: \.self) { kind in
                        EngineCard(kind: kind)
                    }
                } header: {
                    Text(group.isLive ? "Live text" : "Best quality")
                } footer: {
                    if group.engines.contains(where: { !$0.supports(.noDownload) }) {
                        Text("EchoNode downloads what it needs the first time, so the very first dictation may take a little longer.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Section {
                Toggle("Show live-text Speech Engines first", isOn: $settings.preferLiveTextEngines)
            } footer: {
                Text(
                    "Every Speech Engine here already works for regular dictation — this only changes which group you see first."
                )
                .font(.callout)
                .foregroundStyle(.secondary)
            }

            Section {
                Toggle("Show experimental Speech Engines", isOn: $settings.showExperimentalEngines)
            } footer: {
                Text(
                    """
                    Experimental Speech Engines work but aren't offered by default while they're still being evaluated. \
                    Nemotron (live multilingual streaming) is one.
                    """
                )
                .font(.callout)
                .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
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
                // The badge row below has its own per-badge buttons (for
                // hover tooltips) — kept as a sibling here, not nested
                // inside this selection button, since SwiftUI buttons
                // don't nest well.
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
        // No "Download"/"Remove Download" button for Apple's engines at
        // all — see `removeDownload`'s doc comment on `AppleSpeechTranscriptionEngine`
        // for why there's genuinely nothing here to trigger or undo.
        if kind.supports(.noDownload) {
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
                let isInUse = dependencies.modelManager.isInUse(kind)
                VStack(alignment: .trailing, spacing: 2) {
                    Button("Remove Download", role: .destructive) {
                        isConfirmingRemoval = true
                    }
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
    }
}
